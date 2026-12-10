#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""零宽字符编解码器：把任意文本藏进不可见的 Unicode 字符里，再原样还原。"""

from __future__ import annotations

import argparse
import ctypes
import os
import sys
import time
import zlib
from pathlib import Path

APP_NAME = "零宽字符编解码器"
APP_VERSION = "1.0"

ALPHABETS = {
    "default": ("\u200b", "\u200c", "\u200d", "\u2060"),
    "classic": ("\u200b", "\u200c", "\u200d", "\ufeff"),
    "math": ("\u2060", "\u2061", "\u2062", "\u2063"),
}
ALPHABET_NOTES = {
    "default": "推荐：四个都是真正的零宽字符",
    "classic": "经典组合，但 U+FEFF 容易被当成 BOM 删掉",
    "math": "被过滤的概率最低，个别字体会把 2061-2063 画成方框",
}

MAGIC = b"ZW"
FORMAT_VERSION = 1
HEADER_SIZE = 12
FLAG_ZLIB = 0x01
MAX_BODY = 32 * 1024 * 1024

_MAGIC_BITS = bytes(
    value
    for byte in MAGIC + bytes([FORMAT_VERSION])
    for value in ((byte >> 6) & 3, (byte >> 4) & 3, (byte >> 2) & 3, byte & 3)
)
_ALL_SYMBOLS = frozenset(ch for alphabet in ALPHABETS.values() for ch in alphabet)


class ZwError(Exception):
    """能直接展示给用户的错误。"""


# ---------------------------------------------------------------- 位与符号


def _bits_of(data: bytes) -> list[int]:
    """把字节串拆成 2 位一组的值，每字节 4 组、高位在前。"""
    values: list[int] = []
    append = values.append
    for byte in data:
        append((byte >> 6) & 3)
        append((byte >> 4) & 3)
        append((byte >> 2) & 3)
        append(byte & 3)
    return values


def _take_bytes(values: list[int], start: int, count: int) -> bytes:
    """从 2 位值数组里取出 count 个字节。"""
    out = bytearray(count)
    for index in range(count):
        base = start + index * 4
        out[index] = (
            (values[base] << 6)
            | (values[base + 1] << 4)
            | (values[base + 2] << 2)
            | values[base + 3]
        )
    return bytes(out)


def bytes_to_zw(data: bytes, alphabet: tuple[str, str, str, str]) -> str:
    chars: list[str] = []
    append = chars.append
    for byte in data:
        append(alphabet[(byte >> 6) & 3])
        append(alphabet[(byte >> 4) & 3])
        append(alphabet[(byte >> 2) & 3])
        append(alphabet[byte & 3])
    return "".join(chars)


# ---------------------------------------------------------------- 编码


def encode(
    text: str,
    alphabet: str = "default",
    compress: str = "auto",
    carrier: str = "",
) -> tuple[str, dict]:
    if alphabet not in ALPHABETS:
        raise ZwError(f"未知字母表 {alphabet!r}，可选：{', '.join(ALPHABETS)}")
    if compress not in ("auto", "on", "off"):
        raise ZwError(f"未知压缩模式 {compress!r}")

    raw = text.encode("utf-8", "surrogatepass")
    flags = 0
    body = raw
    if compress == "on":
        body = zlib.compress(raw, 9)
        flags |= FLAG_ZLIB
    elif compress == "auto" and len(raw) >= 24:
        packed = zlib.compress(raw, 9)
        if len(packed) + 4 < len(raw):
            body = packed
            flags |= FLAG_ZLIB

    crc = zlib.crc32(body) & 0xFFFFFFFF
    header = (
        MAGIC
        + bytes([FORMAT_VERSION, flags])
        + len(body).to_bytes(4, "big")
        + crc.to_bytes(4, "big")
    )
    payload = bytes_to_zw(header + body, ALPHABETS[alphabet])

    info = {
        "chars": len(text),
        "bytes": len(raw),
        "symbols": len(payload),
        "header_symbols": HEADER_SIZE * 4,
        "body_bytes": len(body),
        "compressed": bool(flags & FLAG_ZLIB),
        "alphabet": alphabet,
        "crc": crc,
        "flags": flags,
    }
    return carrier + payload, info


# ---------------------------------------------------------------- 解码


def decode(text: str, alphabet: str | None = None) -> tuple[str, dict]:
    if alphabet is not None and alphabet not in ALPHABETS:
        raise ZwError(f"未知字母表 {alphabet!r}")
    candidates = [alphabet] if alphabet else list(ALPHABETS)
    has_any_symbol = any(ch in _ALL_SYMBOLS for ch in text)
    trailing_error: str | None = None

    for name in candidates:
        alphabet_chars = ALPHABETS[name]
        lookup = {ch: value for value, ch in enumerate(alphabet_chars)}
        values = [lookup[ch] for ch in text if ch in lookup]
        if len(values) < HEADER_SIZE * 4:
            continue

        raw_values = bytes(values)
        start = raw_values.find(_MAGIC_BITS)
        while start != -1:
            if start + HEADER_SIZE * 4 > len(values):
                break
            header = _take_bytes(values, start, HEADER_SIZE)
            flags = header[3]
            length = int.from_bytes(header[4:8], "big")
            crc = int.from_bytes(header[8:12], "big")

            if flags & ~FLAG_ZLIB or length > MAX_BODY:
                start = raw_values.find(_MAGIC_BITS, start + 1)
                continue

            body_start = start + HEADER_SIZE * 4
            needed = body_start + length * 4
            if needed > len(values):
                missing = needed - len(values)
                trailing_error = (
                    f"数据不完整：表头声明正文 {length} 字节，"
                    f"实际少了 {missing // 4} 个字节（{missing} 个零宽字符），可能被平台截断"
                )
                break

            body = _take_bytes(values, body_start, length)
            if (zlib.crc32(body) & 0xFFFFFFFF) != crc:
                raise ZwError("CRC 校验失败：零宽字符被改动过（或被别的字符插进了载荷中间）")

            if flags & FLAG_ZLIB:
                try:
                    body = zlib.decompress(body)
                except zlib.error as exc:
                    raise ZwError(f"zlib 解压失败：{exc}") from exc

            try:
                result = body.decode("utf-8", "surrogatepass")
            except UnicodeDecodeError as exc:
                raise ZwError(f"正文不是合法的 UTF-8：{exc}") from exc

            info = {
                "alphabet": name,
                "offset": start,
                "body_bytes": len(body),
                "compressed": bool(flags & FLAG_ZLIB),
                "chars": len(result),
                "crc": crc,
            }
            return result, info

    if not has_any_symbol:
        raise ZwError("没有找到零宽字符：请确认复制完整，或先用本程序编码")
    if trailing_error:
        raise ZwError(trailing_error)
    raise ZwError("未找到 ZW 表头：这串零宽字符不是本程序生成的，或者开头已被删改")


def _visualize(text: str, limit: int = 160) -> str:
    parts = []
    for ch in text[:limit]:
        if ch in _ALL_SYMBOLS:
            parts.append(f"⟦U+{ord(ch):04X}⟧")
        else:
            parts.append(ch)
    if len(text) > limit:
        parts.append(" …")
    return "".join(parts)


def analyze(text: str) -> dict:
    counts: dict[str, int] = {}
    for ch in text:
        if ch in _ALL_SYMBOLS:
            counts[ch] = counts.get(ch, 0) + 1

    result: dict = {
        "total": sum(counts.values()),
        "counts": counts,
        "alphabet": None,
        "offset": None,
        "flags": None,
        "length": None,
        "crc": None,
        "preview": b"",
        "decoded": None,
        "error": None,
    }

    for name in ALPHABETS:
        chars = ALPHABETS[name]
        lookup = {ch: value for value, ch in enumerate(chars)}
        values = [lookup[ch] for ch in text if ch in lookup]
        if len(values) < HEADER_SIZE * 4:
            continue
        start = bytes(values).find(_MAGIC_BITS)
        if start == -1:
            continue
        header = _take_bytes(values, start, HEADER_SIZE)
        result.update(
            alphabet=name,
            offset=start,
            flags=header[3],
            length=int.from_bytes(header[4:8], "big"),
            crc=int.from_bytes(header[8:12], "big"),
        )
        body_start = start + HEADER_SIZE * 4
        preview_len = min(result["length"], 48)
        if body_start + preview_len * 4 <= len(values):
            result["preview"] = _take_bytes(values, body_start, preview_len)
        try:
            decoded, _ = decode(text, name)
            result["decoded"] = decoded
        except ZwError as exc:
            result["error"] = str(exc)
        break
    return result


# ---------------------------------------------------------------- 剪贴板

_CF_UNICODETEXT = 13
_GMEM_MOVEABLE = 0x0002

if os.name == "nt":
    _user32 = ctypes.WinDLL("user32", use_last_error=True)
    _kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    _user32.OpenClipboard.argtypes = [ctypes.c_void_p]
    _user32.OpenClipboard.restype = ctypes.c_bool
    _user32.CloseClipboard.restype = ctypes.c_bool
    _user32.EmptyClipboard.restype = ctypes.c_bool
    _user32.GetClipboardData.argtypes = [ctypes.c_uint]
    _user32.GetClipboardData.restype = ctypes.c_void_p
    _user32.SetClipboardData.argtypes = [ctypes.c_uint, ctypes.c_void_p]
    _user32.SetClipboardData.restype = ctypes.c_void_p
    _kernel32.GlobalAlloc.argtypes = [ctypes.c_uint, ctypes.c_size_t]
    _kernel32.GlobalAlloc.restype = ctypes.c_void_p
    _kernel32.GlobalLock.argtypes = [ctypes.c_void_p]
    _kernel32.GlobalLock.restype = ctypes.c_void_p
    _kernel32.GlobalUnlock.argtypes = [ctypes.c_void_p]
    _kernel32.GlobalFree.argtypes = [ctypes.c_void_p]
    _kernel32.GlobalFree.restype = ctypes.c_void_p


def _open_clipboard() -> None:
    for _ in range(10):
        if _user32.OpenClipboard(None):
            return
        time.sleep(0.02)
    raise ZwError("剪贴板被其他程序占用，请稍后再试，或用 -o 保存到文件")


def clipboard_get() -> str:
    if os.name != "nt":
        return _tk_clipboard("get")
    _open_clipboard()
    try:
        handle = _user32.GetClipboardData(_CF_UNICODETEXT)
        if not handle:
            return ""
        pointer = _kernel32.GlobalLock(handle)
        if not pointer:
            return ""
        try:
            return ctypes.wstring_at(pointer)
        finally:
            _kernel32.GlobalUnlock(handle)
    finally:
        _user32.CloseClipboard()


def clipboard_set(text: str) -> None:
    if os.name != "nt":
        _tk_clipboard("set", text)
        return
    data = text.encode("utf-16-le", "surrogatepass") + b"\x00\x00"
    _open_clipboard()
    try:
        _user32.EmptyClipboard()
        handle = _kernel32.GlobalAlloc(_GMEM_MOVEABLE, len(data))
        if not handle:
            raise ZwError("申请剪贴板内存失败")
        pointer = _kernel32.GlobalLock(handle)
        if not pointer:
            _kernel32.GlobalFree(handle)
            raise ZwError("锁定剪贴板内存失败")
        ctypes.memmove(pointer, data, len(data))
        _kernel32.GlobalUnlock(handle)
        if not _user32.SetClipboardData(_CF_UNICODETEXT, handle):
            _kernel32.GlobalFree(handle)
            raise ZwError("写入剪贴板失败")
    finally:
        _user32.CloseClipboard()


def _tk_clipboard(action: str, text: str = "") -> str:
    import tkinter as tk

    root = tk.Tk()
    root.withdraw()
    try:
        if action == "get":
            return root.clipboard_get()
        root.clipboard_clear()
        root.clipboard_append(text)
        root.update()
        return ""
    finally:
        root.destroy()


# ---------------------------------------------------------------- 输入输出


def decode_bytes(data: bytes, encoding: str | None = None) -> str:
    if encoding and encoding != "auto":
        try:
            return data.decode(encoding)
        except UnicodeDecodeError as exc:
            raise ZwError(f"按 {encoding} 解码失败：{exc}") from exc
    for name in ("utf-8-sig", "gbk"):
        try:
            return data.decode(name)
        except UnicodeDecodeError:
            continue
    raise ZwError("无法识别文件编码（试过 UTF-8 和 GBK），可以用 --encoding 指定")


def read_text_file(path: str | Path, encoding: str | None = None) -> str:
    return decode_bytes(Path(path).read_bytes(), encoding)


def write_text_file(path: str | Path, text: str) -> None:
    Path(path).write_bytes(text.encode("utf-8", "surrogatepass"))


def read_source(args, prompt: str | None = None) -> str | None:
    text = getattr(args, "text", None)
    if text is not None:
        return text
    source = getattr(args, "input", None)
    if source is not None:
        data = sys.stdin.buffer.read() if source == "-" else Path(source).read_bytes()
        return decode_bytes(data, getattr(args, "encoding", None))
    if getattr(args, "clip", False):
        return clipboard_get()
    if prompt is not None:
        return input(prompt)
    return None


# ---------------------------------------------------------------- 命令行


def _symbol_values(zw: str, alphabet: str, limit: int = 400) -> list[int]:
    lookup = {ch: value for value, ch in enumerate(ALPHABETS[alphabet])}
    return [lookup[ch] for ch in zw[:limit] if ch in lookup]


def encode_report(info: dict, zw: str) -> str:
    marks = " ".join(f"U+{ord(ch):04X}" for ch in ALPHABETS[info["alphabet"]])
    values = " ".join(str(v) for v in _symbol_values(zw, info["alphabet"], 24))
    lines = [
        f"字母表：{info['alphabet']}（{marks}）",
        f"原文：{info['chars']} 个字符 / {info['bytes']} 字节（UTF-8）",
        f"零宽字符：{info['symbols']} 个（表头 48 + 正文 {info['symbols'] - 48}）",
        f"压缩：{'是' if info['compressed'] else '否'}（正文 {info['body_bytes']} 字节）",
        f"CRC32：0x{info['crc']:08X}",
        f"前 24 个符号：{values}",
    ]
    return "\n".join(lines)


def decode_report(info: dict) -> str:
    return (
        f"解码成功：{info['chars']} 个字符 / {info['body_bytes']} 字节，"
        f"字母表 {info['alphabet']}，载荷从第 {info['offset']} 个符号开始，"
        f"{'已解压' if info['compressed'] else '未压缩'}"
    )


def cmd_encode(args) -> int:
    text = read_source(args, prompt="请输入要隐藏的文本，然后按回车：")
    if text is None:
        raise ZwError("没有输入文本")
    if text == "":
        print("提示：输入是空的，只会生成一个空载荷（48 个零宽字符）", file=sys.stderr)

    zw, info = encode(
        text,
        args.alphabet,
        "off" if args.no_compress else "auto",
        args.carrier or "",
    )

    if args.output:
        write_text_file(args.output, zw)
        print(f"已写入 {Path(args.output).resolve()}")
    elif args.stdout:
        sys.stdout.write(zw)
        sys.stdout.flush()
        if sys.stdout.isatty():
            print("\n（上面是零宽字符，看不见是正常的）", file=sys.stderr)
    else:
        try:
            clipboard_set(zw)
            print(f"已复制到剪贴板（{len(zw)} 个零宽字符）")
        except ZwError as exc:
            fallback = Path("zwtext.txt").resolve()
            write_text_file(fallback, zw)
            print(f"剪贴板不可用（{exc}），已保存到 {fallback}")

    print(encode_report(info, zw))
    return 0


def cmd_decode(args) -> int:
    text = read_source(args)
    if text is None:
        text = clipboard_get()
        if not text:
            raise ZwError("剪贴板是空的：请先复制隐藏文本，或用 -t / -i 指定输入")
        print("（没有指定输入，已从剪贴板读取）", file=sys.stderr)

    result, info = decode(text, args.alphabet)
    if args.output:
        write_text_file(args.output, result)
        print(f"已写入 {Path(args.output).resolve()}（{len(result)} 个字符）")
    else:
        sys.stdout.write(result)
        if not result.endswith("\n"):
            sys.stdout.write("\n")
    print(decode_report(info), file=sys.stderr)
    return 0


def cmd_show(args) -> int:
    text = read_source(args)
    if text is None:
        text = clipboard_get()
        if not text:
            raise ZwError("剪贴板是空的：请先复制隐藏文本，或用 -t / -i 指定输入")
        print("（没有指定输入，已从剪贴板读取）", file=sys.stderr)

    report = analyze(text)
    print(f"输入共 {len(text)} 个字符，其中零宽字符 {report['total']} 个")
    if report["counts"]:
        marks = "  ".join(
            f"U+{ord(ch):04X}={count}" for ch, count in sorted(report["counts"].items())
        )
        print(f"分组统计：{marks}")
    if report["alphabet"]:
        flags = report["flags"]
        print(f"识别字母表：{report['alphabet']}（{ALPHABET_NOTES[report['alphabet']]}）")
        print(
            f"表头：魔数 ZW ✓  版本 {FORMAT_VERSION}  "
            f"标志 0b{flags:08b}（{'zlib 压缩' if flags & FLAG_ZLIB else '未压缩'}）  "
            f"正文 {report['length']} 字节  CRC32 0x{report['crc']:08X}"
        )
        if report["preview"]:
            print("正文前 48 字节：" + " ".join(f"{b:02X}" for b in report["preview"]))
        if report["decoded"] is not None:
            preview = report["decoded"][:80].replace("\n", "⏎")
            print(f"解码结果：{len(report['decoded'])} 个字符，预览：{preview}")
        else:
            print(f"解码失败：{report['error']}")
    else:
        print("未找到 ZW 表头：可能不是本程序生成的，或者表头被删改过")

    values = _symbol_values(text, report["alphabet"], 32) if report["alphabet"] else []
    if values:
        print("符号串预览：" + " ".join(str(v) for v in values))
    if any(ch not in _ALL_SYMBOLS for ch in text):
        print("可视化：" + _visualize(text))
    return 0


def cmd_gui(args) -> int:
    return run_gui()


# ---------------------------------------------------------------- 自测


def _check_roundtrip(text: str, alphabet: str = "default", compress: str = "auto") -> None:
    zw, _ = encode(text, alphabet, compress)
    extra = set(zw) - set(ALPHABETS[alphabet])
    assert not extra, f"输出里混进了别的字符：{extra!r}"
    back, _ = decode(zw)
    assert back == text, f"往返不一致：{text!r} != {back!r}"


def _check_error(func, needle: str) -> None:
    try:
        func()
    except ZwError as exc:
        assert needle in str(exc), f"错误信息里没有 {needle!r}：{exc}"
        return
    raise AssertionError("本来应该报错，却没有报错")


def _selftest_cases() -> list[tuple[str, callable]]:
    cases: list[tuple[str, callable]] = []

    cases.append(("空字符串", lambda: _check_roundtrip("")))
    cases.append(("英文数字符号", lambda: _check_roundtrip("Hello, world! 123 @#$%")))
    cases.append(("中文", lambda: _check_roundtrip("你好，世界！")))
    cases.append(("中英数符号混排", lambda: _check_roundtrip("ABCabc123，。！@#￥%…&*（）【】——中文")))
    cases.append(("emoji 与 ZWJ 家庭", lambda: _check_roundtrip("😀🎉👨‍👩‍👧‍👦")))
    cases.append(("换行制表符", lambda: _check_roundtrip("a\nb\tc\r\nd")))
    cases.append(("组合字符两种写法", lambda: _check_roundtrip("e\u0301 é")))
    cases.append(("孤立代理项", lambda: _check_roundtrip("A\ud800B")))

    for alphabet in ALPHABETS:
        cases.append(
            (f"字母表 {alphabet}", lambda a=alphabet: _check_roundtrip("测试 Test 123", a))
        )
        cases.append(
            (
                f"压缩开关 {alphabet}",
                lambda a=alphabet: (
                    _check_roundtrip("重复重复重复重复重复重复重复重复" * 3, a, "on"),
                    _check_roundtrip("重复重复重复重复重复重复重复重复" * 3, a, "off"),
                ),
            )
        )

    def compressed_shorter() -> None:
        text = "零宽字符编码器" * 20
        _, plain = encode(text, "default", "off")
        _, packed = encode(text, "default", "on")
        assert packed["symbols"] < plain["symbols"], packed

    cases.append(("压缩确实更短", compressed_shorter))

    def carrier() -> None:
        zw, _ = encode("秘密", "default", "auto", "看一下：")
        assert zw.startswith("看一下：")
        back, _ = decode(zw)
        assert back == "秘密"

    cases.append(("可见文字载体", carrier))

    def auto_alphabet() -> None:
        zw, _ = encode("自动识别", "math", "auto")
        back, info = decode(zw)
        assert back == "自动识别" and info["alphabet"] == "math", info

    cases.append(("自动识别字母表", auto_alphabet))

    def carrier_noise() -> None:
        zw, _ = encode("混在文字里", "default", "auto")
        noisy = "开头😀" + zw + "结尾"
        back, _ = decode(noisy)
        assert back == "混在文字里"

    cases.append(("混在普通文字和 emoji 中", carrier_noise))

    def tampered() -> None:
        zw, _ = encode("这是一段会被改动的文字", "default", "off")
        alphabet = ALPHABETS["default"]
        chars = list(zw)
        chars[60] = alphabet[(alphabet.index(chars[60]) + 1) % 4]
        _check_error(lambda: decode("".join(chars)), "CRC")

    cases.append(("篡改被 CRC 抓到", tampered))

    def truncated() -> None:
        zw, _ = encode("这是一段会被截断的文字", "default", "off")
        _check_error(lambda: decode(zw[:-20]), "不完整")

    cases.append(("截断被长度检查抓到", truncated))

    cases.append(
        (
            "没有零宽字符",
            lambda: _check_error(lambda: decode("普通文字，没有零宽字符"), "没有找到零宽字符"),
        )
    )
    cases.append(
        (
            "魔数不匹配",
            lambda: _check_error(
                lambda: decode("你好" + "\u200b\u200c\u200d" * 20), "未找到 ZW 表头"
            ),
        )
    )

    def file_roundtrip() -> None:
        import shutil
        import tempfile

        folder = Path(tempfile.mkdtemp())
        try:
            target = folder / "zw.txt"
            text = "文件往返测试\n第二行"
            write_text_file(target, text)
            assert read_text_file(target) == text
            zw, _ = encode(text)
            write_text_file(target, zw)
            assert decode(read_text_file(target))[0] == text
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    cases.append(("文件读写往返", file_roundtrip))

    def gbk_file() -> None:
        import shutil
        import tempfile

        folder = Path(tempfile.mkdtemp())
        try:
            target = folder / "gbk.txt"
            target.write_bytes("中文GBK编码".encode("gbk"))
            assert read_text_file(target) == "中文GBK编码"
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    cases.append(("GBK 文件自动识别", gbk_file))

    def long_text() -> None:
        text = "中文ABC123，。" * 2000
        zw, info = encode(text)
        assert len(zw) == 48 + (info["body_bytes"] * 4), info
        back, _ = decode(zw)
        assert back == text

    cases.append(("长文本 2 万字符", long_text))

    def clipboard() -> None:
        if os.name != "nt":
            raise RuntimeError("SKIP 非 Windows")
        backup = clipboard_get()
        try:
            sample = "剪贴板往返 ABC 123"
            clipboard_set(sample)
            assert clipboard_get() == sample
        finally:
            try:
                if backup:
                    clipboard_set(backup)
            except ZwError:
                pass

    cases.append(("剪贴板往返", clipboard))

    def payload_twice() -> None:
        zw, _ = encode("第一次")
        first, _ = decode(zw + zw)
        assert first == "第一次"

    cases.append(("重复载荷取第一个", payload_twice))

    return cases


def cmd_selftest(args) -> int:
    verbose = args.verbose
    passed = failed = skipped = 0
    for name, func in _selftest_cases():
        try:
            func()
        except RuntimeError as exc:
            skipped += 1
            print(f"SKIP  {name}（{exc}）")
        except Exception as exc:  # noqa: BLE001 - 自测需要收集所有失败
            failed += 1
            print(f"FAIL  {name}：{exc}")
        else:
            passed += 1
            if verbose:
                print(f"PASS  {name}")
    total = passed + failed + skipped
    print(f"\n共 {total} 项：通过 {passed}，失败 {failed}，跳过 {skipped}")
    return 0 if failed == 0 else 1


# ---------------------------------------------------------------- 图形界面

BG = "#F0F0F0"
TEXT = "#000000"
BTN_FACE = "#E1E1E1"
BTN_BORDER = "#ADADAD"
BTN_HOVER = "#E5F1FB"
BTN_HOVER_BORDER = "#7EB4EA"
BTN_PRESS = "#CCE4F7"
BTN_PRESS_BORDER = "#569DE5"
ACCENT_BORDER = "#3C7FB1"
FIELD_BG = "#FFFFFF"
FIELD_BORDER = "#ABADB3"
FOCUS_BORDER = "#7EB4EA"
SEL_BG = "#3399FF"
DISABLED = "#838383"

UI_FONT = ("Microsoft YaHei UI", 9)
MONO_FONT = ("Consolas", 9)

HELP_TEXT = """零宽字符编解码器 —— 原理速览

1. 什么是零宽字符
   有些 Unicode 字符在屏幕上不占位置，复制粘贴时却真实存在：
   U+200B 零宽空格、U+200C 零宽不连字、U+200D 零宽连接符、U+2060 单词连接符。

2. 怎么把文字变成它们
   先转成 UTF-8 字节；每个字节 8 位，拆成 4 组 2 位，每组换成 1 个零宽字符：
       00 → U+200B      01 → U+200C
       10 → U+200D      11 → U+2060
   所以 1 个英文字符 = 4 个零宽字符，1 个汉字 = 12 个。

3. 为什么能还原
   开头固定 12 字节表头：魔数 "ZW"、版本、标志、正文字节数、CRC32。
   解码时先找魔数，读出长度和校验值，再按 4 个符号一组还原字节。

4. 长度参考
   中文 1 字 3 字节 → 12 个零宽字符；英文 1 字节 → 4 个；表头固定 48 个。
   聊天软件对消息长度有限制，太长可能被截断。

5. 注意
   这不是加密，只是"看不见"，任何人拿到本程序都能解开。
   有些平台会删掉零宽字符，可以用命令行 show 命令检查一串隐藏文字有没有被破坏。
"""


def apply_win7_style(root) -> None:
    from tkinter import ttk

    style = ttk.Style(root)
    style.theme_use("clam")

    style.configure(".", background=BG, foreground=TEXT, font=UI_FONT, borderwidth=0)
    style.configure("TFrame", background=BG)
    style.configure("TLabel", background=BG, foreground=TEXT)
    style.configure(
        "TLabelframe",
        background=BG,
        bordercolor="#C8C8C8",
        lightcolor="#FFFFFF",
        darkcolor="#C8C8C8",
        relief="groove",
        borderwidth=1,
    )
    style.configure("TLabelframe.Label", background=BG, foreground=TEXT)

    style.configure(
        "TButton",
        background=BTN_FACE,
        foreground=TEXT,
        bordercolor=BTN_BORDER,
        lightcolor="#FFFFFF",
        darkcolor="#C8C8C8",
        relief="raised",
        borderwidth=1,
        padding=(12, 3),
        font=UI_FONT,
    )
    style.map(
        "TButton",
        background=[("pressed", BTN_PRESS), ("active", BTN_HOVER)],
        bordercolor=[("pressed", BTN_PRESS_BORDER), ("active", BTN_HOVER_BORDER)],
        lightcolor=[("pressed", "#BFE0F5"), ("active", "#EFF8FF")],
        darkcolor=[("pressed", "#9CC9E8"), ("active", "#A9D3F0")],
    )
    style.configure(
        "Accent.TButton",
        background="#EAF6FD",
        bordercolor=ACCENT_BORDER,
        lightcolor="#FFFFFF",
        darkcolor="#9CC9E8",
        relief="raised",
        borderwidth=1,
        padding=(12, 3),
        font=UI_FONT,
    )
    style.map(
        "Accent.TButton",
        background=[("pressed", "#CCE4F7"), ("active", "#F5FAFF")],
        bordercolor=[("pressed", "#2C628F"), ("active", "#3C7FB1")],
    )

    style.configure(
        "TNotebook",
        background=BG,
        bordercolor=BTN_BORDER,
        lightcolor="#FFFFFF",
        darkcolor="#C8C8C8",
        tabmargins=(2, 4, 2, 0),
    )
    style.configure(
        "TNotebook.Tab",
        background="#E8E8E8",
        foreground=TEXT,
        padding=(18, 4),
        bordercolor=BTN_BORDER,
        lightcolor="#FFFFFF",
        darkcolor="#C8C8C8",
    )
    style.map(
        "TNotebook.Tab",
        background=[("selected", "#FFFFFF"), ("active", "#F0F8FF")],
        foreground=[("selected", TEXT)],
    )

    style.configure(
        "TEntry",
        fieldbackground=FIELD_BG,
        bordercolor=FIELD_BORDER,
        lightcolor="#FFFFFF",
        darkcolor="#FFFFFF",
        padding=2,
    )
    style.map("TEntry", bordercolor=[("focus", FOCUS_BORDER)])

    style.configure(
        "TCombobox",
        fieldbackground=FIELD_BG,
        background=BTN_FACE,
        bordercolor=FIELD_BORDER,
        arrowcolor=TEXT,
        padding=2,
    )
    style.map(
        "TCombobox",
        fieldbackground=[("readonly", FIELD_BG)],
        bordercolor=[("focus", FOCUS_BORDER)],
    )

    style.configure("TCheckbutton", background=BG, foreground=TEXT, padding=2)
    style.map(
        "TCheckbutton",
        background=[("active", BG)],
        foreground=[("disabled", DISABLED)],
    )


class CodecApp:
    def __init__(self, root) -> None:
        import tkinter as tk
        from tkinter import ttk

        self.tk = tk
        self.ttk = ttk
        self.root = root
        self.last_payload = ""

        root.title(APP_NAME)
        root.configure(bg=BG)
        root.geometry("840x660")
        root.minsize(700, 520)
        apply_win7_style(root)
        root.option_add("*Font", UI_FONT)

        self.status_var = tk.StringVar(value="就绪")
        self._build_menu()
        self._build_body()
        self._build_statusbar()
        self._center()

    # -- 布局 ---------------------------------------------------------

    def _build_menu(self) -> None:
        tk = self.tk
        menubar = tk.Menu(self.root)

        file_menu = tk.Menu(menubar, tearoff=0)
        file_menu.add_command(label="打开文本文件…", accelerator="Ctrl+O", command=self.on_load)
        file_menu.add_command(label="保存零宽字符…", command=self.on_save_payload)
        file_menu.add_command(label="保存解码结果…", command=self.on_save_result)
        file_menu.add_separator()
        file_menu.add_command(label="退出", command=self.root.destroy)
        menubar.add_cascade(label="文件(F)", underline=3, menu=file_menu)

        edit_menu = tk.Menu(menubar, tearoff=0)
        edit_menu.add_command(label="复制", accelerator="Ctrl+C", command=self.on_copy)
        edit_menu.add_command(label="粘贴", accelerator="Ctrl+V", command=self.on_paste)
        edit_menu.add_separator()
        edit_menu.add_command(label="清空当前页", command=self.on_clear)
        menubar.add_cascade(label="编辑(E)", underline=3, menu=edit_menu)

        help_menu = tk.Menu(menubar, tearoff=0)
        help_menu.add_command(label="使用说明", command=self.on_help)
        help_menu.add_command(label="关于", command=self.on_about)
        menubar.add_cascade(label="帮助(H)", underline=3, menu=help_menu)

        self.root.config(menu=menubar)
        self.root.bind("<Control-o>", lambda _event: self.on_load())
        self.root.bind("<Control-s>", lambda _event: self.on_save_payload())
        self.root.bind("<Control-c>", lambda _event: self.on_copy())
        self.root.bind("<Control-v>", lambda _event: self.on_paste())

    def _build_body(self) -> None:
        self.notebook = self.ttk.Notebook(self.root)
        self.notebook.pack(fill="both", expand=True, padx=10, pady=(8, 6))
        self._build_encode_page()
        self._build_decode_page()
        self._build_help_page()
        self.notebook.bind("<<NotebookTabChanged>>", lambda _event: self._update_hint())

    def _text_box(self, parent, height: int, readonly: bool, mono: bool = False):
        tk = self.tk
        frame = self.ttk.Frame(parent)
        frame.pack(fill="both", expand=True)
        widget = tk.Text(
            frame,
            height=height,
            wrap="word",
            undo=not readonly,
            font=MONO_FONT if mono else UI_FONT,
            bg=FIELD_BG,
            fg=TEXT,
            relief="sunken",
            bd=1,
            highlightthickness=1,
            highlightbackground=FIELD_BORDER,
            highlightcolor=FOCUS_BORDER,
            selectbackground=SEL_BG,
            selectforeground="#FFFFFF",
            insertbackground=TEXT,
            padx=6,
            pady=4,
        )
        scroll = self.ttk.Scrollbar(frame, orient="vertical", command=widget.yview)
        widget.configure(yscrollcommand=scroll.set)
        widget.pack(side="left", fill="both", expand=True)
        scroll.pack(side="right", fill="y")
        if readonly:
            widget.configure(state="disabled")
        return widget

    def _build_encode_page(self) -> None:
        ttk = self.ttk
        page = ttk.Frame(self.notebook, padding=10)
        self.notebook.add(page, text="  编码  ")

        box_input = ttk.LabelFrame(page, text=" 原文 ", padding=8)
        box_input.pack(fill="both", expand=True)
        self.input_text = self._text_box(box_input, 8, readonly=False)

        options = ttk.Frame(page)
        options.pack(fill="x", pady=(8, 0))
        ttk.Label(options, text="字母表：").pack(side="left")
        self.alphabet_var = self.tk.StringVar(value="default")
        combo = ttk.Combobox(
            options,
            textvariable=self.alphabet_var,
            state="readonly",
            width=10,
            values=list(ALPHABETS),
        )
        combo.pack(side="left")
        combo.bind("<<ComboboxSelected>>", lambda _event: self._update_hint())
        ttk.Label(options, text=ALPHABET_NOTES["default"], foreground="#4A4A4A").pack(
            side="left", padx=(10, 0)
        )
        self.compress_var = self.tk.BooleanVar(value=True)
        ttk.Checkbutton(
            options, text="自动压缩", variable=self.compress_var
        ).pack(side="right")

        buttons = ttk.Frame(page)
        buttons.pack(fill="x", pady=(8, 0))
        ttk.Button(
            buttons, text="编码并复制", style="Accent.TButton", command=self.on_encode
        ).pack(side="right")
        ttk.Button(buttons, text="保存到文件…", command=self.on_save_payload).pack(
            side="right", padx=(0, 8)
        )
        ttk.Button(buttons, text="清空", command=self.on_clear_encode).pack(
            side="right", padx=(0, 8)
        )

        box_info = ttk.LabelFrame(page, text=" 编码信息 ", padding=8)
        box_info.pack(fill="both", expand=True, pady=(8, 0))
        self.info_text = self._text_box(box_info, 7, readonly=True, mono=True)

    def _build_decode_page(self) -> None:
        ttk = self.ttk
        page = ttk.Frame(self.notebook, padding=10)
        self.notebook.add(page, text="  解码  ")

        box_input = ttk.LabelFrame(page, text=" 隐藏文本（粘贴到这里） ", padding=8)
        box_input.pack(fill="both", expand=True)
        self.decode_input = self._text_box(box_input, 7, readonly=False)

        buttons = ttk.Frame(page)
        buttons.pack(fill="x", pady=(8, 0))
        ttk.Button(buttons, text="解码", style="Accent.TButton", command=self.on_decode).pack(
            side="right"
        )
        ttk.Button(buttons, text="从剪贴板粘贴", command=self.on_paste_hidden).pack(
            side="right", padx=(0, 8)
        )
        ttk.Button(buttons, text="清空", command=self.on_clear_decode).pack(
            side="right", padx=(0, 8)
        )

        box_result = ttk.LabelFrame(page, text=" 解码结果 ", padding=8)
        box_result.pack(fill="both", expand=True, pady=(8, 0))
        self.result_text = self._text_box(box_result, 9, readonly=True)

        bottom = ttk.Frame(page)
        bottom.pack(fill="x", pady=(8, 0))
        ttk.Button(bottom, text="复制结果", command=self.on_copy_result).pack(side="right")
        ttk.Button(bottom, text="保存结果…", command=self.on_save_result).pack(
            side="right", padx=(0, 8)
        )

    def _build_help_page(self) -> None:
        ttk = self.ttk
        page = ttk.Frame(self.notebook, padding=10)
        self.notebook.add(page, text="  原理  ")
        self.help_text = self._text_box(page, 20, readonly=True)
        self._set_text(self.help_text, HELP_TEXT)

    def _build_statusbar(self) -> None:
        bar = self.tk.Label(
            self.root,
            textvariable=self.status_var,
            anchor="w",
            relief="sunken",
            bd=1,
            bg=BG,
            fg=TEXT,
            padx=8,
            pady=2,
        )
        bar.pack(side="bottom", fill="x")

    def _center(self) -> None:
        self.root.update_idletasks()
        width = self.root.winfo_width()
        height = self.root.winfo_height()
        x = (self.root.winfo_screenwidth() - width) // 2
        y = (self.root.winfo_screenheight() - height) // 2
        self.root.geometry(f"+{max(x, 0)}+{max(y, 0)}")

    # -- 小工具 -------------------------------------------------------

    def _set_text(self, widget, value: str) -> None:
        widget.configure(state="normal")
        widget.delete("1.0", "end")
        widget.insert("1.0", value)
        widget.configure(state="disabled")

    def _get_text(self, widget) -> str:
        return widget.get("1.0", "end-1c")

    def _set_status(self, message: str) -> None:
        self.status_var.set(message)

    def _update_hint(self) -> None:
        note = ALPHABET_NOTES.get(self.alphabet_var.get(), "")
        self._set_status(f"字母表 {self.alphabet_var.get()}：{note}")

    def _error(self, message: str) -> None:
        from tkinter import messagebox

        messagebox.showerror(APP_NAME, message, parent=self.root)

    def _copy(self, text: str, what: str) -> None:
        if not text:
            self._error(f"没有可复制的{what}")
            return
        try:
            clipboard_set(text)
        except ZwError as exc:
            self._error(str(exc))
            return
        self._set_status(f"已复制{what}")

    # -- 编码页动作 ---------------------------------------------------

    def on_encode(self) -> None:
        text = self._get_text(self.input_text)
        if text == "":
            self._error("原文是空的，请先输入要隐藏的文字")
            return
        try:
            zw, info = encode(
                text,
                self.alphabet_var.get(),
                "auto" if self.compress_var.get() else "off",
            )
        except ZwError as exc:
            self._error(str(exc))
            return

        self.last_payload = zw
        self._set_text(self.info_text, encode_report(info, zw))
        copied = True
        try:
            clipboard_set(zw)
        except ZwError:
            copied = False
        tail = "，已复制到剪贴板" if copied else "，复制失败，请点『保存到文件…』"
        self._set_status(
            f"编码完成：原文 {info['chars']} 字 / {info['bytes']} 字节，"
            f"零宽字符 {info['symbols']} 个{tail}"
        )

    def on_clear_encode(self) -> None:
        self.input_text.delete("1.0", "end")
        self._set_text(self.info_text, "")
        self.last_payload = ""
        self._set_status("已清空编码页")

    def on_save_payload(self) -> None:
        if not self.last_payload:
            self._error("还没有编码结果，请先点『编码并复制』")
            return
        path = self._ask_save("保存零宽字符", "zwtext.txt")
        if not path:
            return
        write_text_file(path, self.last_payload)
        self._set_status(f"零宽字符已保存到 {path}")

    # -- 解码页动作 ---------------------------------------------------

    def on_decode(self) -> None:
        text = self._get_text(self.decode_input)
        if not text:
            self._error("请先把隐藏文本粘贴到上面的框里")
            return
        try:
            result, info = decode(text)
        except ZwError as exc:
            self._error(str(exc))
            self._set_status("解码失败")
            return
        self._set_text(self.result_text, result)
        self._set_status(
            f"解码完成：{info['chars']} 个字符，字母表 {info['alphabet']}，"
            f"载荷从第 {info['offset']} 个符号开始"
        )

    def on_paste_hidden(self) -> None:
        try:
            text = clipboard_get()
        except ZwError as exc:
            self._error(str(exc))
            return
        if not text:
            self._error("剪贴板是空的")
            return
        self.decode_input.delete("1.0", "end")
        self.decode_input.insert("1.0", text)
        self._set_status("已从剪贴板粘贴，点『解码』还原原文")

    def on_clear_decode(self) -> None:
        self.decode_input.delete("1.0", "end")
        self._set_text(self.result_text, "")
        self._set_status("已清空解码页")

    def on_copy_result(self) -> None:
        self._copy(self._get_text(self.result_text), "解码结果")

    def on_save_result(self) -> None:
        text = self._get_text(self.result_text)
        if not text:
            self._error("还没有解码结果")
            return
        path = self._ask_save("保存解码结果", "decoded.txt")
        if not path:
            return
        write_text_file(path, text)
        self._set_status(f"解码结果已保存到 {path}")

    def _ask_save(self, title: str, default_name: str) -> str:
        from tkinter import filedialog

        return filedialog.asksaveasfilename(
            parent=self.root,
            title=title,
            defaultextension=".txt",
            initialfile=default_name,
            filetypes=[("文本文件", "*.txt"), ("所有文件", "*.*")],
        )

    # -- 菜单动作 -----------------------------------------------------

    def on_load(self) -> None:
        from tkinter import filedialog

        path = filedialog.askopenfilename(
            parent=self.root,
            title="打开文本文件",
            filetypes=[("文本文件", "*.txt"), ("所有文件", "*.*")],
        )
        if not path:
            return
        try:
            text = read_text_file(path)
        except ZwError as exc:
            self._error(str(exc))
            return
        self.input_text.delete("1.0", "end")
        self.input_text.insert("1.0", text)
        self.notebook.select(0)
        self._set_status(f"已载入 {path}（{len(text)} 个字符）")

    def _focused_text(self):
        widget = self.root.focus_get()
        if widget is None:
            return None
        if isinstance(widget, self.tk.Text):
            return widget
        parent = widget.master
        while parent is not None:
            if isinstance(parent, self.tk.Text):
                return parent
            parent = getattr(parent, "master", None)
        return None

    def on_copy(self) -> None:
        widget = self._focused_text()
        if widget is None:
            self._set_status("先把光标放进要复制的文本框")
            return
        widget.event_generate("<<Copy>>")
        self._set_status("已复制选中内容")

    def on_paste(self) -> None:
        widget = self._focused_text()
        if widget is None:
            self._set_status("先把光标放进要粘贴的文本框")
            return
        if str(widget.cget("state")) == "disabled":
            self._set_status("这个文本框是只读的")
            return
        widget.event_generate("<<Paste>>")

    def on_clear(self) -> None:
        if self.notebook.index("current") == 0:
            self.on_clear_encode()
        elif self.notebook.index("current") == 1:
            self.on_clear_decode()

    def on_help(self) -> None:
        self.notebook.select(2)

    def on_about(self) -> None:
        from tkinter import messagebox

        messagebox.showinfo(
            APP_NAME,
            f"{APP_NAME} {APP_VERSION}\n\n"
            "把文本编码成零宽字符，肉眼看不见，解码后原样还原。\n"
            "这不是加密：编码规则是公开的。",
            parent=self.root,
        )


def run_gui() -> int:
    if os.name == "nt":
        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(1)
        except Exception:
            pass
    try:
        import tkinter as tk
    except ImportError:
        print("没有找到 tkinter，无法打开图形界面；请用命令行模式。", file=sys.stderr)
        return 1

    root = tk.Tk()
    CodecApp(root)
    root.mainloop()
    return 0


# ---------------------------------------------------------------- 入口


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="zwcodec.py",
        description=f"{APP_NAME} {APP_VERSION}：把文本编码成零宽字符，或还原回来。",
        epilog="不带参数运行会直接打开图形界面。",
    )
    parser.add_argument("--version", action="version", version=f"{APP_NAME} {APP_VERSION}")
    subparsers = parser.add_subparsers(dest="command")

    def add_source(parser_, prompt_help: str) -> None:
        group = parser_.add_argument_group("输入（三选一）")
        group.add_argument("-t", "--text", help="直接给出文本")
        group.add_argument("-i", "--input", metavar="文件", help="从文件读取，- 表示标准输入")
        group.add_argument("--clip", action="store_true", help="从剪贴板读取")
        parser_.add_argument(
            "--encoding",
            default="auto",
            help="输入文件的编码：auto（默认）/ utf-8 / utf-8-sig / gbk",
        )

    encode_parser = subparsers.add_parser("encode", help="把文本编码成零宽字符")
    add_source(encode_parser, "")
    encode_parser.add_argument("-o", "--output", metavar="文件", help="输出到文件")
    encode_parser.add_argument("--stdout", action="store_true", help="直接写到标准输出")
    encode_parser.add_argument(
        "--alphabet", choices=list(ALPHABETS), default="default", help="零宽字符字母表"
    )
    encode_parser.add_argument("--no-compress", action="store_true", help="关闭自动压缩")
    encode_parser.add_argument("--carrier", metavar="前缀文字", help="在零宽串前面加可见文字")
    encode_parser.set_defaults(func=cmd_encode)

    decode_parser = subparsers.add_parser("decode", help="把零宽字符还原成文本")
    add_source(decode_parser, "")
    decode_parser.add_argument("-o", "--output", metavar="文件", help="输出到文件")
    decode_parser.add_argument(
        "--alphabet", choices=list(ALPHABETS), default=None, help="强制指定字母表"
    )
    decode_parser.set_defaults(func=cmd_decode)

    show_parser = subparsers.add_parser("show", help="查看零宽字符串的内部结构")
    add_source(show_parser, "")
    show_parser.set_defaults(func=cmd_show)

    gui_parser = subparsers.add_parser("gui", help="打开图形界面")
    gui_parser.set_defaults(func=cmd_gui)

    test_parser = subparsers.add_parser("selftest", help="运行自测")
    test_parser.add_argument("-v", "--verbose", action="store_true", help="打印每一项")
    test_parser.set_defaults(func=cmd_selftest)

    return parser


def _setup_stdout() -> None:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass


def main(argv: list[str] | None = None) -> int:
    _setup_stdout()
    parser = build_parser()
    args = parser.parse_args(argv)
    if not getattr(args, "command", None):
        return run_gui()
    try:
        return args.func(args)
    except ZwError as exc:
        print(f"错误：{exc}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\n已取消", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
