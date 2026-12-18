"""Request 18: render a .mkpx file to an animated lossless WebP with the app's own exporter.

    python render_webp.py FILE.mkpx [scale]     # writes FILE.webp; scale defaults to 8

It loads the engine library the app ships (`makapix_ffi.dll`, built by
`cargo build -p makapix-ffi --release`) and calls the same `mkpx_load` and `mkpx_export_webp`
the app's Export calls, so the file is what the app itself would write.
"""
import ctypes
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DLL = os.path.join(HERE, "..", "..", "target", "release", "makapix_ffi.dll")


def main():
    src = sys.argv[1]
    scale = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    lib = ctypes.CDLL(os.path.abspath(DLL))
    lib.mkpx_new.restype = ctypes.c_void_p
    lib.mkpx_new.argtypes = [ctypes.c_uint16, ctypes.c_uint16]
    lib.mkpx_load.restype = ctypes.c_int
    lib.mkpx_load.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t]
    lib.mkpx_export_webp.restype = ctypes.c_void_p
    lib.mkpx_export_webp.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint64)]
    lib.mkpx_free_bytes.argtypes = [ctypes.c_void_p, ctypes.c_uint64]
    lib.mkpx_free.argtypes = [ctypes.c_void_p]
    data = open(src, "rb").read()
    s = lib.mkpx_new(8, 8)
    code = lib.mkpx_load(s, data, len(data))
    if code < 0:
        sys.exit(f"{src}: mkpx_load returned {code}")
    n = ctypes.c_uint64(0)
    buf = lib.mkpx_export_webp(s, scale, ctypes.byref(n))
    if not buf:
        sys.exit(f"{src}: the export failed")
    out = os.path.splitext(src)[0] + ".webp"
    with open(out, "wb") as fh:
        fh.write(ctypes.string_at(buf, n.value))
    lib.mkpx_free_bytes(buf, n.value)
    lib.mkpx_free(s)
    print(f"{out}: {n.value} bytes at {scale}x")


if __name__ == "__main__":
    main()
