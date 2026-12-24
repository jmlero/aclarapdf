#include "aclarapdf/engine.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

using namespace aclarapdf;

#define CHECK(condition)                                                       \
    do {                                                                       \
        if (!(condition)) {                                                    \
            std::fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            std::exit(1);                                                      \
        }                                                                      \
    } while (0)

namespace {

std::string stream(const std::string& dictionary, const std::string& body) {
    return "<< " + dictionary + " /Length " + std::to_string(body.size()) + " >>\nstream\n" +
           body + "\nendstream";
}

// Page 1 (200 x 100): text, a red square, and a form field drawn in green.
// Page 2: the same text and square, rotated by 90 degrees.
void write_sample(const std::string& path) {
    const std::vector<std::string> objects = {
        "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [7 0 R] >> >>",
        "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 5 0 R /Annots [7 0 R]"
        " /Resources << /Font << /F1 6 0 R >> >> >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Rotate 90"
        " /Contents 5 0 R /Resources << /Font << /F1 6 0 R >> >> >>",
        stream("", "1 0 0 rg 0 80 20 20 re f 0 g BT /F1 12 Tf 40 50 Td (Hello caf\\351 hello) Tj ET"),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /F 4 /Rect [180 0 200 20]"
        " /P 3 0 R /AP << /N 8 0 R >> >>",
        stream("/Type /XObject /Subtype /Form /BBox [0 0 20 20]", "0 1 0 rg 0 0 20 20 re f"),
    };
    std::string pdf = "%PDF-1.7\n";
    std::string xref = "xref\n0 " + std::to_string(objects.size() + 1) + "\n0000000000 65535 f \n";
    for (std::size_t i = 0; i < objects.size(); ++i) {
        char entry[32];
        std::snprintf(entry, sizeof(entry), "%010zu 00000 n \n", pdf.size());
        xref += entry;
        pdf += std::to_string(i + 1) + " 0 obj\n" + objects[i] + "\nendobj\n";
    }
    const std::size_t xref_offset = pdf.size();
    pdf += xref + "trailer\n<< /Root 1 0 R /Size " + std::to_string(objects.size() + 1) +
           " >>\nstartxref\n" + std::to_string(xref_offset) + "\n%%EOF\n";
    std::ofstream(path, std::ios::binary) << pdf;
}

std::vector<std::uint8_t> draw(const Page& page, const Tile& tile) {
    std::vector<std::uint8_t> pixels(static_cast<std::size_t>(tile.width) * tile.height * 4);
    CHECK(page.render(tile, pixels.data(), tile.width * 4) == Status::ok);
    return pixels;
}

bool is_color(const std::vector<std::uint8_t>& pixels, int width, int x, int y, int r, int g, int b) {
    const std::uint8_t* p = &pixels[(static_cast<std::size_t>(y) * width + x) * 4];
    return p[0] == b && p[1] == g && p[2] == r && p[3] == 255;
}

}  // namespace

int main() {
    const std::string path = "engine_test_sample.pdf";
    write_sample(path);

    Document document;
    CHECK(Document::open("does-not-exist.pdf", "", document) == Status::file_error);
    const std::string broken = "engine_test_broken.pdf";
    std::ofstream(broken) << "not a pdf";
    CHECK(Document::open(broken, "", document) == Status::format_error);
    CHECK(document.page_count() == 0);

    CHECK(Document::open(path, "", document) == Status::ok);
    CHECK(document.page_count() == 2);
    CHECK(document.page_size(0).width == 200 && document.page_size(0).height == 100);
    CHECK(document.page_size(1).width == 100 && document.page_size(1).height == 200);

    Page page;
    CHECK(document.load_page(-1, page) == Status::invalid_argument);
    CHECK(document.load_page(2, page) == Status::invalid_argument);
    CHECK(document.load_page(0, page) == Status::ok);

    // Colors, including the form field.
    const Tile whole{2.0, 0, 0, 400, 200};
    const auto pixels = draw(page, whole);
    CHECK(is_color(pixels, 400, 10, 10, 255, 0, 0));
    CHECK(is_color(pixels, 400, 390, 190, 0, 255, 0));
    CHECK(is_color(pixels, 400, 390, 10, 255, 255, 255));

    // Tiles drawn one by one match the whole page.
    for (int y = 0; y < 200; y += 100) {
        for (int x = 0; x < 400; x += 100) {
            const auto part = draw(page, {2.0, x, y, 100, 100});
            for (int row = 0; row < 100; ++row) {
                CHECK(std::memcmp(&part[row * 400], &pixels[((y + row) * 400 + x) * 4], 400) == 0);
            }
        }
    }

    // Bad input and cancelling.
    std::vector<std::uint8_t> buffer(400 * 200 * 4);
    CHECK(page.render({0.0, 0, 0, 10, 10}, buffer.data(), 40) == Status::invalid_argument);
    CHECK(page.render({1.0, 0, 0, 10, 10}, buffer.data(), 39) == Status::invalid_argument);
    CHECK(page.render({1e12, 0, 0, 10, 10}, buffer.data(), 40) == Status::invalid_argument);
    CHECK(Page().render(whole, buffer.data(), 1600) == Status::invalid_argument);
    const std::atomic<bool> cancel{true};
    CHECK(page.render(whole, buffer.data(), 1600, &cancel) == Status::cancelled);
    CHECK(draw(page, whole) == pixels);

    // Text and search.
    CHECK(page.text() == "Hello caf\xC3\xA9 hello");
    CHECK(page.find("hello").size() == 2);
    CHECK(page.find("hello", true).size() == 1);
    CHECK(page.find("missing").empty());
    const auto matches = page.find("caf\xC3\xA9");
    CHECK(matches.size() == 1 && matches[0].start == 6 && matches[0].count == 4);
    CHECK(matches[0].rects.size() == 1);

    // Match positions are as displayed: the baseline is 50 points from both the
    // top and the bottom of page 1, and "Hello" starts 40 points from the left.
    const Rect flat = page.find("Hello", true).at(0).rects.at(0);
    CHECK(flat.left > 39 && flat.left < 43 && flat.right > 60 && flat.right < 75);
    CHECK(flat.top > 38 && flat.top < 44 && flat.bottom > 48 && flat.bottom < 54);
    Page rotated;
    CHECK(document.load_page(1, rotated) == Status::ok);
    const Rect turned = rotated.find("Hello", true).at(0).rects.at(0);
    CHECK(turned.top > 39 && turned.top < 43 && turned.bottom > 60 && turned.bottom < 75);
    CHECK(turned.left > 46 && turned.left < 52 && turned.right > 56 && turned.right < 62);

    // Many threads can share the engine and get the same result.
    std::vector<std::thread> threads;
    std::atomic<int> wrong{0};
    for (int i = 0; i < 8; ++i) {
        threads.emplace_back([&] {
            for (int k = 0; k < 20; ++k) {
                Document own;
                Page own_page;
                if (Document::open(path, "", own) != Status::ok ||
                    own.load_page(0, own_page) != Status::ok || draw(own_page, whole) != pixels) {
                    ++wrong;
                }
            }
        });
    }
    for (auto& thread : threads) thread.join();
    CHECK(wrong == 0);

    // A page keeps its document open.
    document = Document();
    CHECK(draw(page, whole) == pixels);

    std::remove(broken.c_str());
    std::puts("all tests passed");
    return 0;
}
