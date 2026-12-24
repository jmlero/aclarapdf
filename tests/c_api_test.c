/* Compiled as C, so it also checks that the header is valid C. */
#include "aclarapdf/c_api.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition)                                                         \
    do {                                                                         \
        if (!(condition)) {                                                      \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition);      \
            return 1;                                                            \
        }                                                                        \
    } while (0)

/* Objects without an xref table: PDFium rebuilds it. */
static const char kSample[] =
    "%PDF-1.7\n"
    "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
    "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n"
    "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 4 0 R"
    " /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n"
    "4 0 obj\n<< /Length 73 >>\nstream\n"
    "1 0 0 rg 0 80 20 20 re f 0 g BT /F1 12 Tf 40 50 Td (Hello and hello) Tj ET\nendstream\nendobj\n"
    "5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n"
    "trailer\n<< /Root 1 0 R /Size 6 >>\n%%EOF\n";

int main(void) {
    const char* path = "c_api_test_sample.pdf";
    FILE* file = fopen(path, "wb");
    CHECK(file);
    CHECK(fwrite(kSample, 1, sizeof(kSample) - 1, file) == sizeof(kSample) - 1);
    CHECK(fclose(file) == 0);

    int32_t status = 0;
    CHECK(!aclara_document_open("does-not-exist.pdf", NULL, &status));
    CHECK(status != 0 && strlen(aclara_status_text(status)) > 0);

    aclara_document* document = aclara_document_open(path, NULL, &status);
    CHECK(document && status == 0);
    CHECK(aclara_document_page_count(document) == 1);
    double width = 0, height = 0;
    aclara_document_page_size(document, 0, &width, &height);
    CHECK(width == 200 && height == 100);

    CHECK(!aclara_page_load(document, 1, &status) && status != 0);
    aclara_page* page = aclara_page_load(document, 0, &status);
    CHECK(page && status == 0);
    aclara_document_close(document);

    static uint8_t pixels[200 * 100 * 4];
    CHECK(aclara_page_render(page, 1, 0, 0, 200, 100, pixels, 800, NULL) == 0);
    const uint8_t* red = &pixels[(5 * 200 + 5) * 4];
    CHECK(red[0] == 0 && red[1] == 0 && red[2] == 255 && red[3] == 255);

    aclara_cancel* cancel = aclara_cancel_create();
    CHECK(cancel);
    CHECK(aclara_page_render(page, 1, 0, 0, 200, 100, pixels, 800, cancel) == 0);
    aclara_cancel_trigger(cancel);
    status = aclara_page_render(page, 1, 0, 0, 200, 100, pixels, 800, cancel);
    CHECK(strcmp(aclara_status_text(status), "cancelled") == 0);
    aclara_cancel_destroy(cancel);

    char* text = aclara_page_text(page);
    CHECK(text && strcmp(text, "Hello and hello") == 0);
    aclara_free(text);

    int32_t count = 0;
    aclara_match_rect* rects = aclara_page_find(page, "hello", 0, &count);
    CHECK(rects && count == 2 && rects[0].match == 0 && rects[1].match == 1);
    CHECK(rects[0].left < rects[1].left && rects[0].top < rects[0].bottom);
    aclara_free(rects);
    CHECK(!aclara_page_find(page, "missing", 0, &count) && count == 0);

    aclara_page_close(page);
    puts("all tests passed");
    return 0;
}
