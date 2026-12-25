module gitd.util;

import std.algorithm, std.array, std.conv, std.string, std.path;
import std.file;

/// Error reported to the user as "fatal: ...".
class GitError : Exception
{
    this(string msg) { super(msg); }
}

/// Throws GitError when the condition is false.
void enforceGit(bool cond, lazy string msg)
{
    if (!cond) throw new GitError(msg);
}

/// Lower-case hexadecimal form of raw bytes.
string toHex(const(ubyte)[] bytes)
{
    static immutable digits = "0123456789abcdef";
    auto r = new char[bytes.length * 2];
    foreach (i, b; bytes)
    {
        r[i * 2] = digits[b >> 4];
        r[i * 2 + 1] = digits[b & 15];
    }
    return r.idup;
}

/// Parses a hexadecimal string into raw bytes.
ubyte[] fromHex(const(char)[] s)
{
    static int nibble(char c)
    {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        throw new GitError("bad hex digit");
    }
    enforceGit(s.length % 2 == 0, "odd hex length");
    auto r = new ubyte[s.length / 2];
    foreach (i; 0 .. r.length)
        r[i] = cast(ubyte)(nibble(s[i * 2]) << 4 | nibble(s[i * 2 + 1]));
    return r;
}

unittest
{
    assert(toHex([0x00, 0xab, 0xff]) == "00abff");
    assert(fromHex("00abff") == cast(ubyte[])[0x00, 0xab, 0xff]);
}

/// True when s is a full 40 digit lower-case object id.
bool isHexId(const(char)[] s)
{
    if (s.length != 40) return false;
    foreach (char c; s)
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
    return true;
}

unittest
{
    assert(isHexId("e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"));
    assert(!isHexId("e69de29"));
    assert(!isHexId("Z69de29bb2d1d6434b8b29ae775ad8c2e48c5391"));
}

/// SHA-1 of data as a hex string.
string sha1Hex(const(ubyte)[] data)
{
    import std.digest.sha : sha1Of;
    auto d = sha1Of(data);
    return toHex(d[]);
}

/// Compresses data in zlib format.
ubyte[] deflateBytes(const(ubyte)[] data)
{
    import std.zlib : compress;
    return cast(ubyte[]) compress(data);
}

/// Inflates one zlib stream from the start of src and reports the bytes used.
ubyte[] inflatePrefix(const(ubyte)[] src, out size_t used)
{
    import etc.c.zlib;
    z_stream zs;
    enforceGit(inflateInit(&zs) == Z_OK, "zlib init failed");
    scope (exit) inflateEnd(&zs);
    zs.next_in = cast(ubyte*) src.ptr;
    zs.avail_in = cast(uint) min(src.length, cast(size_t) uint.max);
    auto result = appender!(ubyte[]);
    ubyte[16384] buf;
    int rc;
    do
    {
        zs.next_out = buf.ptr;
        zs.avail_out = buf.length;
        rc = inflate(&zs, Z_NO_FLUSH);
        enforceGit(rc == Z_OK || rc == Z_STREAM_END, "corrupt zlib data");
        result.put(buf[0 .. buf.length - zs.avail_out]);
    } while (rc != Z_STREAM_END);
    used = zs.total_in;
    return result[];
}

/// Inflates a complete zlib stream.
ubyte[] inflateBytes(const(ubyte)[] src)
{
    size_t used;
    return inflatePrefix(src, used);
}

unittest
{
    auto data = cast(const(ubyte)[]) "hello hello hello";
    size_t used;
    auto packed = deflateBytes(data);
    assert(inflatePrefix(packed ~ cast(ubyte[]) "tail", used) == data);
    assert(used == packed.length);
}

/// CRC-32 as stored in pack index files.
uint crc32Of(const(ubyte)[] data)
{
    import std.zlib : crc32;
    return crc32(0, data);
}

/// Reads a big-endian 32 bit integer.
uint be32(const(ubyte)[] d, size_t at)
{
    enforceGit(at + 4 <= d.length, "truncated data");
    return (cast(uint) d[at] << 24) | (d[at + 1] << 16) | (d[at + 2] << 8) | d[at + 3];
}

/// Encodes a big-endian 32 bit integer.
ubyte[] put32(ulong v)
{
    return [cast(ubyte)(v >> 24), cast(ubyte)(v >> 16), cast(ubyte)(v >> 8), cast(ubyte) v];
}

unittest
{
    assert(be32(put32(0x01020304), 0) == 0x01020304);
}

/// Reads a whole file as bytes.
ubyte[] readBytes(string path)
{
    return cast(ubyte[]) read(path);
}

/// Writes through a temporary file so readers never see partial content.
void writeAtomic(string path, const(void)[] data)
{
    mkdirRecurse(dirName(path));
    auto tmp = path ~ ".lock";
    enforceGit(!exists(tmp), "Unable to create '" ~ tmp ~ "': File exists");
    write(tmp, data);
    scope (failure) if (exists(tmp)) remove(tmp);
    rename(tmp, path);
}

/// Reads a small text file, or returns fallback when it is missing.
string readTextOr(string path, string fallback = null)
{
    if (!exists(path) || !isFile(path)) return fallback;
    return cast(string) read(path);
}

/// Rejects paths from trees or the index that could escape the work tree.
void checkSafePath(string path)
{
    enforceGit(path.length > 0 && path[0] != '/', "unsafe path: " ~ path);
    foreach (part; path.split("/"))
        enforceGit(part != "" && part != "." && part != ".." && part.toLower != ".git"
            && part.indexOf('\0') < 0, "unsafe path: " ~ path);
}

unittest
{
    import std.exception : assertThrown, assertNotThrown;
    assertNotThrown(checkSafePath("a/b.txt"));
    assertThrown!GitError(checkSafePath("../x"));
    assertThrown!GitError(checkSafePath("a/.GIT/config"));
    assertThrown!GitError(checkSafePath("/etc/passwd"));
}
