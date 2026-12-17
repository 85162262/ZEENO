#include "AE5Lzo.h"
#include "minilzo.h"

int ae5_lzo1x_decompress(const uint8_t *src, uint32_t srcLen,
                         uint8_t *dst, uint32_t *dstLen) {
    if (lzo_init() != LZO_E_OK) {
        return -1;
    }
    lzo_uint outLen = (lzo_uint)*dstLen;
    int result = lzo1x_decompress_safe((const unsigned char *)src, (lzo_uint)srcLen,
                                       (unsigned char *)dst, &outLen, NULL);
    if (result == LZO_E_OK) {
        *dstLen = (uint32_t)outLen;
    }
    return result;
}
