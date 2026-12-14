# ZYNPJ 极核智行 2.1.57 · 镜像表零长度分区修正

## 一句话

2.1.56 把 V299_V2 / ZEEHO 从 `3/8` 修到 `7/8`，最后一条是镜像表第 5 条 `opt.`。它是**合法的零长度分区**，官方脚本按空数据算 MD5（`d41d8cd98f00b204e9800998ecf8427e`），2.1.56 的 `length > 0` 守卫把它误判成“区间越界”。2.1.57 允许 `length=0`，19/19 恢复命中。

## 根因

`GEMINI_PACK_AE5i_1.0.1_V299_V2_ZEEHO.BIN` 的镜像表第 5 条：

| 字段 | 值 |
|---|---|
| 名称 | `opt.` |
| offset | `0xB8A800`（+1024 = `0xB8AC00`） |
| length | `0x00000000` |
| 表内 MD5 | `d41d8cd98f00b204e9800998ecf8427e` |
| 官方实算 | 空切片 MD5，同上，匹配 |

2.1.56 的这段守卫是：

```swift
guard start >= 0, length > 0, start + length <= data.count else {
    failures.append("#\(index + 1) \(name) 区间越界")
    continue
}
```

`length > 0` 直接拒绝 `opt.`，于是显示 `18/19 条命中；#5 opt. 区间越界`。

2.1.57 改成：

```swift
guard start >= 0, start <= data.count, start + length <= data.count else {
    failures.append("#\(index + 1) \(name) 区间越界")
    continue
}
```

零长度分区只要起点合法，就按空数据算 MD5，与官方 `check_gemini_pack.py` 的 `hashlib.md5(fw[1024+off:1024+off+ln])` 完全一致。

## 回归预期

| 固件 | 官方脚本 | 2.1.56 App | 2.1.57 预期 |
|---|---|---|---|
| `fixed` | 全绿 | 8/8 | 8/8 |
| `V299_V2`（截图同款） | 全绿 | 7/8（#5 opt.） | 8/8 |
| `V299_V2_ZEEHO`（附件） | 全绿 | 7/8（#5 opt.） | 8/8 |
| `V299` | 3 项 FAIL | 5/8 | 5/8，锁定 |
| `V299_FIX` | 2 项 FAIL | 6/8 | 6/8，锁定 |

官方脚本对 ZEEHO 的完整结果：

```
包头 GEMINI / 128094208 B / SW.1.01.15
第2关 2c76bd8aa85df8ff1bfb6953925bede0
第3关 dcrc=38d1c19f hcrc=21c299b6，载荷 96851 B
第4关 19 条全部匹配
第5关 所有分区块 MD5 都能对上
spapp inodes=72 flags=0x440 LZO block=0x8000
spapp 软链接 24 条齐全
结论：全绿，可以交付
```

## 校验

- `check-2.1.57.py`：93 项 PASS，0 FAIL；在 2.1.56 的 91 项基础上，新增“零长度分区”源码断言，并保留 uImage 大端、长度 +72、总长常量断言。
- IPA / TIPA 同一包。
- 构建 run `49218939291`，构建 commit `720d66f`。
- IPA `17,493,416 B`，SHA-256 `63EB5BB4D49EB48841C334C549719C947338CD044005A7D6DC7E480E968E0E3C`。

## 安装

装 2.1.57 后重新选择一次 BIN，不要沿用旧解析缓存。预期 `AE5 出包标准 8/8 通过`，推送按钮恢复。若仍有个位数，请发该 BIN 的 SHA-256 和 8 行明细。
