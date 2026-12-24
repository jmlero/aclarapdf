#include "aclarapdf/engine.h"

#include <fpdf_formfill.h>
#include <fpdf_progressive.h>
#include <fpdf_text.h>
#include <fpdfview.h>

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <limits>
#include <mutex>
#include <new>

namespace aclarapdf {
namespace {

// PDFium is not thread safe, so every call into it holds this lock.
std::unique_lock<std::mutex> lock_pdfium() {
    static std::mutex mutex;
    std::unique_lock<std::mutex> lock(mutex);
    static const bool initialized = [] {
        FPDF_LIBRARY_CONFIG config{};
        config.version = 2;
        FPDF_InitLibraryWithConfig(&config);
        return true;
    }();
    (void)initialized;
    return lock;
}

Status last_error() {
    switch (FPDF_GetLastError()) {
        case FPDF_ERR_FILE: return Status::file_error;
        case FPDF_ERR_FORMAT: return Status::format_error;
        case FPDF_ERR_PASSWORD: return Status::password_required;
        case FPDF_ERR_SECURITY: return Status::unsupported_security;
        case FPDF_ERR_PAGE: return Status::page_error;
        default: return Status::engine_error;
    }
}

// Invalid input becomes U+FFFD.
std::vector<unsigned short> utf8_to_utf16(std::string_view in) {
    std::vector<unsigned short> out;
    for (std::size_t i = 0; i < in.size();) {
        const auto lead = static_cast<unsigned char>(in[i++]);
        const int extra = lead < 0x80 ? 0 : (lead >> 5) == 0x6 ? 1 : (lead >> 4) == 0xE ? 2
                        : (lead >> 3) == 0x1E ? 3 : -1;
        std::uint32_t code = extra <= 0 ? lead : lead & (0x3Fu >> extra);
        bool valid = extra >= 0;
        for (int k = 0; valid && k < extra; ++k) {
            if (i >= in.size() || (static_cast<unsigned char>(in[i]) & 0xC0) != 0x80) {
                valid = false;
            } else {
                code = (code << 6) | (static_cast<unsigned char>(in[i++]) & 0x3F);
            }
        }
        if (!valid || code > 0x10FFFF || (code >= 0xD800 && code < 0xE000)) code = 0xFFFD;
        if (code >= 0x10000) {
            code -= 0x10000;
            out.push_back(static_cast<unsigned short>(0xD800 + (code >> 10)));
            out.push_back(static_cast<unsigned short>(0xDC00 + (code & 0x3FF)));
        } else {
            out.push_back(static_cast<unsigned short>(code));
        }
    }
    return out;
}

std::string utf16_to_utf8(const std::vector<unsigned short>& in) {
    std::string out;
    for (std::size_t i = 0; i < in.size(); ++i) {
        std::uint32_t code = in[i];
        if (code >= 0xD800 && code < 0xDC00 && i + 1 < in.size() && in[i + 1] >= 0xDC00 &&
            in[i + 1] < 0xE000) {
            code = 0x10000 + ((code - 0xD800) << 10) + (in[++i] - 0xDC00);
        } else if (code >= 0xD800 && code < 0xE000) {
            code = 0xFFFD;
        }
        if (code < 0x80) {
            out += static_cast<char>(code);
        } else if (code < 0x800) {
            out += static_cast<char>(0xC0 | (code >> 6));
            out += static_cast<char>(0x80 | (code & 0x3F));
        } else if (code < 0x10000) {
            out += static_cast<char>(0xE0 | (code >> 12));
            out += static_cast<char>(0x80 | ((code >> 6) & 0x3F));
            out += static_cast<char>(0x80 | (code & 0x3F));
        } else {
            out += static_cast<char>(0xF0 | (code >> 18));
            out += static_cast<char>(0x80 | ((code >> 12) & 0x3F));
            out += static_cast<char>(0x80 | ((code >> 6) & 0x3F));
            out += static_cast<char>(0x80 | (code & 0x3F));
        }
    }
    return out;
}

// Call with the PDFium lock held. FPDF_PageToDevice handles rotation and the crop
// box but returns whole pixels, so ask for a page drawn at 64 pixels per point.
Rect to_displayed(FPDF_PAGE page, PageSize size, const Rect& raw) {
    const double units = std::min(64.0, 1e9 / std::max({size.width, size.height, 1.0}));
    const int width = static_cast<int>(std::ceil(size.width * units));
    const int height = static_cast<int>(std::ceil(size.height * units));
    int x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    FPDF_PageToDevice(page, 0, 0, width, height, 0, raw.left, raw.top, &x0, &y0);
    FPDF_PageToDevice(page, 0, 0, width, height, 0, raw.right, raw.bottom, &x1, &y1);
    return {std::min(x0, x1) / units, std::min(y0, y1) / units, std::max(x0, x1) / units,
            std::max(y0, y1) / units};
}

int pause_if_cancelled(IFSDK_PAUSE* pause) {
    const auto* cancel = static_cast<const std::atomic<bool>*>(pause->user);
    return cancel && cancel->load(std::memory_order_relaxed);
}

}  // namespace

namespace detail {

struct DocumentState {
    FPDF_DOCUMENT document = nullptr;
    FPDF_FORMFILLINFO form_info{};  // must outlive `form`
    FPDF_FORMHANDLE form = nullptr;
    int page_count = 0;

    ~DocumentState() {
        const auto lock = lock_pdfium();
        if (form) FPDFDOC_ExitFormFillEnvironment(form);
        if (document) FPDF_CloseDocument(document);
    }
};

struct PageState {
    std::shared_ptr<DocumentState> document;
    FPDF_PAGE page = nullptr;
    FPDF_TEXTPAGE text = nullptr;  // loaded on first use
    PageSize size;

    ~PageState() {
        const auto lock = lock_pdfium();
        if (text) FPDFText_ClosePage(text);
        if (page) {
            if (document->form) FORM_OnBeforeClosePage(page, document->form);
            FPDF_ClosePage(page);
        }
    }

    // Call with the PDFium lock held.
    FPDF_TEXTPAGE load_text() {
        if (!text) text = FPDFText_LoadPage(page);
        return text;
    }
};

}  // namespace detail

const char* to_string(Status status) {
    switch (status) {
        case Status::ok: return "ok";
        case Status::file_error: return "cannot open the file";
        case Status::format_error: return "not a valid PDF";
        case Status::password_required: return "missing or wrong password";
        case Status::unsupported_security: return "unsupported encryption";
        case Status::page_error: return "cannot load the page";
        case Status::invalid_argument: return "invalid argument";
        case Status::cancelled: return "cancelled";
        case Status::engine_error: return "engine error";
    }
    return "unknown";
}

Status Document::open(const std::string& path, const std::string& password, Document& out) {
    // Declared before the lock: on failure its destructor takes the lock itself.
    auto state = std::make_shared<detail::DocumentState>();
    const auto lock = lock_pdfium();
    state->document =
        FPDF_LoadDocument(path.c_str(), password.empty() ? nullptr : password.c_str());
    if (!state->document) return last_error();
    state->page_count = FPDF_GetPageCount(state->document);
    state->form_info.version = 1;
    state->form = FPDFDOC_InitFormFillEnvironment(state->document, &state->form_info);
    if (state->form) FPDF_SetFormFieldHighlightAlpha(state->form, 0);
    out.state_.swap(state);
    return Status::ok;
}

int Document::page_count() const { return state_ ? state_->page_count : 0; }

PageSize Document::page_size(int index) const {
    if (index < 0 || index >= page_count()) return {};
    const auto lock = lock_pdfium();
    FS_SIZEF size{};
    if (!FPDF_GetPageSizeByIndexF(state_->document, index, &size)) return {};
    return {size.width, size.height};
}

Status Document::load_page(int index, Page& out) const {
    if (index < 0 || index >= page_count()) return Status::invalid_argument;
    auto state = std::make_shared<detail::PageState>();
    state->document = state_;
    const auto lock = lock_pdfium();
    state->page = FPDF_LoadPage(state_->document, index);
    if (!state->page) return Status::page_error;
    state->size = {FPDF_GetPageWidthF(state->page), FPDF_GetPageHeightF(state->page)};
    if (state_->form) FORM_OnAfterLoadPage(state->page, state_->form);
    out.state_.swap(state);
    return Status::ok;
}

PageSize Page::size() const { return state_ ? state_->size : PageSize{}; }

Status Page::render(const Tile& tile, std::uint8_t* pixels, int stride,
                    const std::atomic<bool>* cancel) const {
    constexpr int max_side = std::numeric_limits<int>::max() / 4;
    if (!state_ || !pixels || tile.width <= 0 || tile.height <= 0 || tile.width > max_side ||
        stride < tile.width * 4 || !(tile.scale > 0)) {
        return Status::invalid_argument;
    }
    const double full_width = std::max(1.0, std::round(state_->size.width * tile.scale));
    const double full_height = std::max(1.0, std::round(state_->size.height * tile.scale));
    if (!(full_width <= max_side) || !(full_height <= max_side) || tile.x < -max_side ||
        tile.y < -max_side || tile.x > max_side || tile.y > max_side) {
        return Status::invalid_argument;
    }
    const int page_width = static_cast<int>(full_width);
    const int page_height = static_cast<int>(full_height);

    const auto lock = lock_pdfium();
    // The wait for the lock can be long, so check again before starting.
    if (cancel && cancel->load(std::memory_order_relaxed)) return Status::cancelled;

    // PDFium misplaces small glyphs that start left of the bitmap (it computes
    // `x * 3 % 3`, which is negative for negative x), so letters would break at
    // tile edges. Draw a strip to the left as well and leave it out of the copy.
    // Larger text is drawn as paths and is not affected.
    constexpr int glyph_margin = 64;
    const int margin = std::clamp(tile.x, 0, glyph_margin);
    const int left = tile.x - margin;
    const int width = tile.width + margin;

    std::unique_ptr<std::uint8_t[]> wide;
    if (margin > 0) {
        wide.reset(new (std::nothrow) std::uint8_t[static_cast<std::size_t>(width) * 4 *
                                                   static_cast<std::size_t>(tile.height)]);
        if (!wide) return Status::engine_error;
    }
    FPDF_BITMAP bitmap = FPDFBitmap_CreateEx(width, tile.height, FPDFBitmap_BGRA,
                                             wide ? wide.get() : pixels, wide ? width * 4 : stride);
    if (!bitmap) return Status::engine_error;
    FPDFBitmap_FillRect(bitmap, 0, 0, width, tile.height, 0xFFFFFFFF);

    IFSDK_PAUSE pause{1, pause_if_cancelled, const_cast<std::atomic<bool>*>(cancel)};
    const int result = FPDF_RenderPageBitmap_Start(bitmap, state_->page, -left, -tile.y,
                                                   page_width, page_height, 0, FPDF_ANNOT, &pause);
    FPDF_RenderPage_Close(state_->page);

    Status status = Status::engine_error;
    if (result == FPDF_RENDER_DONE) {
        status = Status::ok;
        // FPDF_ANNOT skips form fields; this draws them with their values.
        if (state_->document->form) {
            FPDF_FFLDraw(state_->document->form, bitmap, state_->page, -left, -tile.y,
                         page_width, page_height, 0, FPDF_ANNOT);
        }
    } else if (result == FPDF_RENDER_TOBECONTINUED) {
        status = Status::cancelled;
    }
    FPDFBitmap_Destroy(bitmap);
    if (wide && status == Status::ok) {
        for (int row = 0; row < tile.height; ++row) {
            std::memcpy(pixels + static_cast<std::ptrdiff_t>(row) * stride,
                        wide.get() + (static_cast<std::size_t>(row) * width + margin) * 4,
                        static_cast<std::size_t>(tile.width) * 4);
        }
    }
    return status;
}

std::string Page::text() const {
    if (!state_) return {};
    const auto lock = lock_pdfium();
    FPDF_TEXTPAGE text = state_->load_text();
    const int count = text ? FPDFText_CountChars(text) : 0;
    if (count <= 0) return {};
    // One character can take two UTF-16 units, plus the final zero.
    std::vector<unsigned short> units(static_cast<std::size_t>(count) * 2 + 1);
    const int written = FPDFText_GetText(text, 0, count, units.data());
    units.resize(written > 0 ? static_cast<std::size_t>(written) - 1 : 0);
    return utf16_to_utf8(units);
}

std::vector<TextMatch> Page::find(std::string_view utf8, bool match_case) const {
    std::vector<TextMatch> matches;
    if (!state_ || utf8.empty()) return matches;
    auto needle = utf8_to_utf16(utf8);
    needle.push_back(0);

    const auto lock = lock_pdfium();
    FPDF_TEXTPAGE text = state_->load_text();
    if (!text) return matches;
    FPDF_SCHHANDLE search =
        FPDFText_FindStart(text, needle.data(), match_case ? FPDF_MATCHCASE : 0, 0);
    if (!search) return matches;
    while (FPDFText_FindNext(search)) {
        TextMatch match;
        match.start = FPDFText_GetSchResultIndex(search);
        match.count = FPDFText_GetSchCount(search);
        const int rects = FPDFText_CountRects(text, match.start, match.count);
        for (int i = 0; i < rects; ++i) {
            Rect rect;
            if (FPDFText_GetRect(text, i, &rect.left, &rect.top, &rect.right, &rect.bottom)) {
                match.rects.push_back(to_displayed(state_->page, state_->size, rect));
            }
        }
        matches.push_back(std::move(match));
    }
    FPDFText_FindClose(search);
    return matches;
}

}  // namespace aclarapdf
