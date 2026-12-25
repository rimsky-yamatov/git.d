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

/// Rebuilds a target object from its base and a delta.
ubyte[] applyDelta(const(ubyte)[] base, const(ubyte)[] delta)
{
    size_t pos;
    enforceGit(deltaSize(delta, pos) == base.length, "delta base size mismatch");
    auto size = deltaSize(delta, pos);
    auto result = appender!(ubyte[]);
    while (pos < delta.length)
    {
        ubyte op = delta[pos++];
        if (op & 0x80)
        {
            size_t off, len;
            foreach (i; 0 .. 4)
                if (op & (1 << i))
                {
                    enforceGit(pos < delta.length, "truncated delta");
                    off |= cast(size_t) delta[pos++] << (8 * i);
                }
            foreach (i; 0 .. 3)
                if (op & (0x10 << i))
                {
                    enforceGit(pos < delta.length, "truncated delta");
                    len |= cast(size_t) delta[pos++] << (8 * i);
                }
            if (len == 0) len = 0x10000;
            enforceGit(off + len <= base.length, "delta copy out of range");
            result.put(base[off .. off + len]);
        }
        else
        {
            enforceGit(op != 0 && pos + op <= delta.length, "bad delta opcode");
            result.put(delta[pos .. pos + op]);
            pos += op;
        }
    }
    enforceGit(result[].length == size, "delta result size mismatch");
    return result[];
}

unittest
{
    auto base = cast(const(ubyte)[]) "hello world";
    ubyte[] d = [11, 8, 0x90, 6, 2, 'D', '!'];
    assert(applyDelta(base, d) == cast(const(ubyte)[]) "hello D!");
}
