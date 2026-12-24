#include "aclarapdf/c_api.h"

#include <cstdlib>
#include <cstring>
#include <new>

#include "aclarapdf/engine.h"

using namespace aclarapdf;

struct aclara_document {
    Document value;
};
struct aclara_page {
    Page value;
};
struct aclara_cancel {
    std::atomic<bool> value{false};
};

namespace {

// C++ exceptions (only bad_alloc is expected) must not reach the caller.
template <typename Result, typename Function>
Result guarded(Result fallback, Function function) {
    try {
        return function();
    } catch (...) {
        return fallback;
    }
}

constexpr auto kFailed = static_cast<std::int32_t>(Status::engine_error);

}  // namespace

const char* aclara_status_text(int32_t status) { return to_string(static_cast<Status>(status)); }

aclara_document* aclara_document_open(const char* path, const char* password, int32_t* status) {
    *status = kFailed;
    return guarded<aclara_document*>(nullptr, [&]() -> aclara_document* {
        auto document = std::make_unique<aclara_document>();
        const Status result = Document::open(path, password ? password : "", document->value);
        *status = static_cast<std::int32_t>(result);
        return result == Status::ok ? document.release() : nullptr;
    });
}

void aclara_document_close(aclara_document* document) { delete document; }

int32_t aclara_document_page_count(const aclara_document* document) {
    return document->value.page_count();
}

void aclara_document_page_size(const aclara_document* document, int32_t index, double* width,
                               double* height) {
    const PageSize size = document->value.page_size(index);
    *width = size.width;
    *height = size.height;
}

aclara_page* aclara_page_load(const aclara_document* document, int32_t index, int32_t* status) {
    *status = kFailed;
    return guarded<aclara_page*>(nullptr, [&]() -> aclara_page* {
        auto page = std::make_unique<aclara_page>();
        const Status result = document->value.load_page(index, page->value);
        *status = static_cast<std::int32_t>(result);
        return result == Status::ok ? page.release() : nullptr;
    });
}

void aclara_page_close(aclara_page* page) { delete page; }

int32_t aclara_page_render(const aclara_page* page, double scale, int32_t x, int32_t y,
                           int32_t width, int32_t height, uint8_t* pixels, int32_t stride,
                           const aclara_cancel* cancel) {
    return guarded<std::int32_t>(kFailed, [&] {
        return static_cast<std::int32_t>(page->value.render(
            {scale, x, y, width, height}, pixels, stride, cancel ? &cancel->value : nullptr));
    });
}

char* aclara_page_text(const aclara_page* page) {
    return guarded<char*>(nullptr, [&] {
        const std::string text = page->value.text();
        auto* copy = static_cast<char*>(std::malloc(text.size() + 1));
        if (copy) std::memcpy(copy, text.c_str(), text.size() + 1);
        return copy;
    });
}

aclara_match_rect* aclara_page_find(const aclara_page* page, const char* words, int32_t match_case,
                                    int32_t* rect_count) {
    *rect_count = 0;
    return guarded<aclara_match_rect*>(nullptr, [&]() -> aclara_match_rect* {
        std::vector<aclara_match_rect> rects;
        std::int32_t number = 0;
        for (const TextMatch& match : page->value.find(words, match_case != 0)) {
            for (const Rect& r : match.rects) {
                rects.push_back({number, r.left, r.top, r.right, r.bottom});
            }
            ++number;
        }
        if (rects.empty()) return nullptr;
        const std::size_t bytes = rects.size() * sizeof(aclara_match_rect);
        auto* copy = static_cast<aclara_match_rect*>(std::malloc(bytes));
        if (!copy) return nullptr;
        std::memcpy(copy, rects.data(), bytes);
        *rect_count = static_cast<std::int32_t>(rects.size());
        return copy;
    });
}

void aclara_free(void* memory) { std::free(memory); }

aclara_cancel* aclara_cancel_create(void) { return new (std::nothrow) aclara_cancel; }
void aclara_cancel_trigger(aclara_cancel* cancel) {
    cancel->value.store(true, std::memory_order_relaxed);
}
void aclara_cancel_destroy(aclara_cancel* cancel) { delete cancel; }
