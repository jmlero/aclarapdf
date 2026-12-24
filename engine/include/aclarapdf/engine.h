// AclaraPDF engine layer. No PDFium types appear here, so the engine
// underneath can change without touching the apps.
//
// Every function is safe to call from any thread, but PDFium runs one call at a
// time per process: calls from several threads wait for each other.
#pragma once

#include <atomic>
#include <cstdint>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace aclarapdf {

enum class Status {
    ok,
    file_error,
    format_error,
    password_required,  // no password given, or the wrong one
    unsupported_security,
    page_error,
    invalid_argument,
    cancelled,
    engine_error,
};

const char* to_string(Status status);

// Displayed page size in points (1/72 inch), after page rotation.
struct PageSize {
    double width = 0;
    double height = 0;
};

// Points from the top left of the page as displayed, after rotation and cropping.
struct Rect {
    double left = 0;
    double top = 0;
    double right = 0;
    double bottom = 0;
};

struct TextMatch {
    int start = 0;
    int count = 0;
    std::vector<Rect> rects;
};

// A rectangle of the page, in pixels from the top left of the page drawn at
// `scale` pixels per point.
struct Tile {
    double scale = 1.0;
    int x = 0;
    int y = 0;
    int width = 0;
    int height = 0;
};

namespace detail {
struct DocumentState;
struct PageState;
}

class Page {
public:
    PageSize size() const;

    // Draws a tile on white as BGRA, 8 bits per channel. `pixels` must hold
    // `stride * tile.height` bytes and `stride` must be at least 4 * width.
    // Setting `cancel` from another thread stops the work early.
    Status render(const Tile& tile, std::uint8_t* pixels, int stride,
                  const std::atomic<bool>* cancel = nullptr) const;

    std::string text() const;  // UTF-8
    std::vector<TextMatch> find(std::string_view utf8, bool match_case = false) const;

private:
    friend class Document;
    std::shared_ptr<detail::PageState> state_;
};

class Document {
public:
    // `path` and `password` are UTF-8.
    static Status open(const std::string& path, const std::string& password, Document& out);

    int page_count() const;
    PageSize page_size(int index) const;  // fast: does not load the page

    // `index` starts at 0. The page keeps its document open.
    Status load_page(int index, Page& out) const;

private:
    std::shared_ptr<detail::DocumentState> state_;
};

}  // namespace aclarapdf
