/* C interface to engine.h, for Flutter and other languages.
 * The rules in engine.h apply: any thread may call, but calls wait for each
 * other. Strings are UTF-8. Status 0 is success; other values follow the order
 * of aclarapdf::Status. */
#ifndef ACLARAPDF_C_API_H
#define ACLARAPDF_C_API_H

#include <stdint.h>

#if defined(_WIN32)
#if defined(ACLARAPDF_BUILD)
#define ACLARAPDF_API __declspec(dllexport)
#else
#define ACLARAPDF_API __declspec(dllimport)
#endif
#else
#define ACLARAPDF_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct aclara_document aclara_document;
typedef struct aclara_page aclara_page;
typedef struct aclara_cancel aclara_cancel;

/* Points from the top left of the page as displayed. A match that spans several
 * lines has several rectangles with the same `match` number. */
typedef struct aclara_match_rect {
    int32_t match;
    double left, top, right, bottom;
} aclara_match_rect;

ACLARAPDF_API const char* aclara_status_text(int32_t status);

/* `password` may be NULL. Returns NULL on failure and sets `status`. */
ACLARAPDF_API aclara_document* aclara_document_open(const char* path, const char* password,
                                                    int32_t* status);
ACLARAPDF_API void aclara_document_close(aclara_document* document);
ACLARAPDF_API int32_t aclara_document_page_count(const aclara_document* document);
ACLARAPDF_API void aclara_document_page_size(const aclara_document* document, int32_t index,
                                             double* width, double* height);

/* A page stays usable after its document is closed. */
ACLARAPDF_API aclara_page* aclara_page_load(const aclara_document* document, int32_t index,
                                            int32_t* status);
ACLARAPDF_API void aclara_page_close(aclara_page* page);

/* Draws BGRA pixels. `cancel` may be NULL. Returns the status. */
ACLARAPDF_API int32_t aclara_page_render(const aclara_page* page, double scale, int32_t x,
                                         int32_t y, int32_t width, int32_t height, uint8_t* pixels,
                                         int32_t stride, const aclara_cancel* cancel);

/* Release both results with aclara_free. They return NULL when out of memory;
 * aclara_page_find also returns NULL when nothing matches. */
ACLARAPDF_API char* aclara_page_text(const aclara_page* page);
ACLARAPDF_API aclara_match_rect* aclara_page_find(const aclara_page* page, const char* words,
                                                  int32_t match_case, int32_t* rect_count);
ACLARAPDF_API void aclara_free(void* memory);

/* One use each: trigger from any thread to stop a render early. */
ACLARAPDF_API aclara_cancel* aclara_cancel_create(void);
ACLARAPDF_API void aclara_cancel_trigger(aclara_cancel* cancel);
ACLARAPDF_API void aclara_cancel_destroy(aclara_cancel* cancel);

#ifdef __cplusplus
}
#endif

#endif
