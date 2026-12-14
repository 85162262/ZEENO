#ifndef AE5_LZO_H
#define AE5_LZO_H

#include <stdint.h>

/// LZO1X 解压（SquashFS 元数据/数据块用）。返回 0 表示成功，非 0 为 minilzo 错误码。
int ae5_lzo1x_decompress(const uint8_t *src, uint32_t srcLen,
                         uint8_t *dst, uint32_t *dstLen);

#endif
