#include "aclarapdf/engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <string>
#include <vector>

#if defined(_WIN32)
#define NOMINMAX
#include <windows.h>
#include <psapi.h>
#else
#include <sys/resource.h>
#endif

namespace {

using namespace aclarapdf;
using Clock = std::chrono::steady_clock;

constexpr const char* kUsage =
    "Usage: aclarapdf <command> <file.pdf> [arguments]\n"
    "  info   <file>                       page count and sizes\n"
    "  render <file> <page> <scale> <out>  draw one page to a PPM image\n"
    "  text   <file> <page>                print the text of one page\n"
    "  find   <file> <words>               search the whole document\n"
    "  bench  <file> [scale] [max pages]   time opening and drawing\n"
    "Pages start at 1. Scale is pixels per point (2 = 144 DPI).\n"
    "Set ACLARAPDF_PASSWORD to open a protected file.\n";

double ms_since(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

double peak_memory_mb() {
#if defined(_WIN32)
    PROCESS_MEMORY_COUNTERS counters{};
    GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters));
    return static_cast<double>(counters.PeakWorkingSetSize) / (1024.0 * 1024.0);
#else
    rusage usage{};
    getrusage(RUSAGE_SELF, &usage);
#if defined(__APPLE__)
    return static_cast<double>(usage.ru_maxrss) / (1024.0 * 1024.0);  // bytes
#else
    return static_cast<double>(usage.ru_maxrss) / 1024.0;  // kilobytes
#endif
#endif
}

int fail(const char* what, Status status) {
    std::fprintf(stderr, "%s: %s\n", what, to_string(status));
    return 1;
}

// Draws the whole page. Reuses the memory in `pixels`.
Status draw(const Page& page, double scale, Tile& tile, std::vector<std::uint8_t>& pixels) {
    const double width = std::max(1.0, std::round(page.size().width * scale));
    const double height = std::max(1.0, std::round(page.size().height * scale));
    if (!(width <= 32768) || !(height <= 32768)) return Status::invalid_argument;
    tile = {scale, 0, 0, static_cast<int>(width), static_cast<int>(height)};
    pixels.resize(static_cast<std::size_t>(tile.width) * tile.height * 4);
    return page.render(tile, pixels.data(), tile.width * 4);
}

int info(const Document& document) {
    std::printf("pages: %d\n", document.page_count());
    for (int i = 0; i < document.page_count(); ++i) {
        const PageSize size = document.page_size(i);
        std::printf("%d: %.2f x %.2f pt\n", i + 1, size.width, size.height);
    }
    return 0;
}

int render(const Page& page, double scale, const char* path) {
    Tile tile;
    std::vector<std::uint8_t> pixels;
    if (const Status status = draw(page, scale, tile, pixels); status != Status::ok) {
        return fail("render", status);
    }
    std::vector<char> rgb;
    rgb.reserve(pixels.size() / 4 * 3);
    for (std::size_t i = 0; i < pixels.size(); i += 4) {
        rgb.push_back(static_cast<char>(pixels[i + 2]));
        rgb.push_back(static_cast<char>(pixels[i + 1]));
        rgb.push_back(static_cast<char>(pixels[i]));
    }
    std::ofstream out(path, std::ios::binary);
    out << "P6\n" << tile.width << ' ' << tile.height << "\n255\n";
    out.write(rgb.data(), static_cast<std::streamsize>(rgb.size()));
    out.close();
    if (!out) return fail(path, Status::file_error);
    std::printf("%s: %d x %d\n", path, tile.width, tile.height);
    return 0;
}

int find(const Document& document, const std::string& words) {
    std::size_t total = 0;
    for (int i = 0; i < document.page_count(); ++i) {
        Page page;
        if (document.load_page(i, page) != Status::ok) continue;
        const std::size_t count = page.find(words).size();
        if (count) std::printf("page %d: %zu\n", i + 1, count);
        total += count;
    }
    std::printf("total: %zu\n", total);
    return 0;
}

int bench(const Document& document, double open_ms, double scale, int max_pages) {
    std::vector<double> times;
    std::vector<std::uint8_t> pixels;
    int failed = 0;
    const int pages = std::min(document.page_count(), max_pages);
    for (int i = 0; i < pages; ++i) {
        const auto start = Clock::now();
        Page page;
        Tile tile;
        Status status = document.load_page(i, page);
        if (status == Status::ok) status = draw(page, scale, tile, pixels);
        if (status == Status::ok) {
            times.push_back(ms_since(start));
        } else {
            ++failed;
        }
    }
    std::printf("open:        %.2f ms\n", open_ms);
    std::printf("pages:       %zu drawn, %d failed\n", times.size(), failed);
    if (!times.empty()) {
        std::printf("first page:  %.2f ms\n", times.front());
        double total = 0;
        for (const double t : times) total += t;
        std::sort(times.begin(), times.end());
        const auto rank = static_cast<std::size_t>(std::ceil(0.95 * static_cast<double>(times.size())));
        std::printf("median page: %.2f ms\n", times[times.size() / 2]);
        std::printf("95%% under:   %.2f ms\n", times[rank - 1]);
        std::printf("slowest:     %.2f ms\n", times.back());
        std::printf("total:       %.2f ms\n", total);
    }
    std::printf("peak memory: %.1f MB\n", peak_memory_mb());
    return failed ? 1 : 0;
}

}  // namespace

int main(int argc, char** argv) {
    const std::string command = argc > 1 ? argv[1] : "";
    const bool valid = (command == "info" && argc == 3) || (command == "render" && argc == 6) ||
                       (command == "text" && argc == 4) || (command == "find" && argc == 4) ||
                       (command == "bench" && argc >= 3 && argc <= 5);
    if (!valid) {
        std::fputs(kUsage, stderr);
        return 2;
    }

    const char* password = std::getenv("ACLARAPDF_PASSWORD");
    Document document;
    const auto start = Clock::now();
    const Status opened = Document::open(argv[2], password ? password : "", document);
    const double open_ms = ms_since(start);
    if (opened != Status::ok) return fail(argv[2], opened);

    if (command == "info") return info(document);
    if (command == "find") return find(document, argv[3]);
    if (command == "bench") {
        const double scale = argc > 3 ? std::atof(argv[3]) : 2.0;
        const int max_pages = argc > 4 ? std::atoi(argv[4]) : document.page_count();
        return bench(document, open_ms, scale, max_pages);
    }

    Page page;
    const Status loaded = document.load_page(std::atoi(argv[3]) - 1, page);
    if (loaded != Status::ok) return fail("page", loaded);
    if (command == "render") return render(page, std::atof(argv[4]), argv[5]);
    std::printf("%s\n", page.text().c_str());
    return 0;
}
