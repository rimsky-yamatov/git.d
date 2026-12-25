module gitd.delta;

import std.array;
import gitd.util;

/// Reads the little-endian base-128 integer used in delta headers.
size_t deltaSize(const(ubyte)[] d, ref size_t pos)
{
    size_t value;
    int shift;
    ubyte b;
    do
    {
        enforceGit(pos < d.length, "truncated delta");
        b = d[pos++];
        value |= cast(size_t)(b & 0x7f) << shift;
        shift += 7;
    } while (b & 0x80);
    return value;
}
