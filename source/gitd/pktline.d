module gitd.pktline;

import std.array, std.conv, std.format;
import gitd.util;

/// The flush packet.
enum flushPkt = "0000";

/// Prefixes payload with its four digit length.
ubyte[] pkt(const(char)[] payload)
{
    enforceGit(payload.length <= 65516, "packet too long");
    return cast(ubyte[])(format("%04x", payload.length + 4) ~ payload);
}

/// One decoded packet; flush packets have flush set.
struct Packet
{
    const(ubyte)[] data;
    bool flush;
}

/// Reads the next packet and advances the slice.
Packet readPacket(ref const(ubyte)[] s)
{
    enforceGit(s.length >= 4, "unexpected end of stream");
    size_t len = packetLength(s[0 .. 4]);
    if (len < 4)
    {
        s = s[4 .. $];
        return Packet(null, true);
    }
    enforceGit(len <= s.length, "truncated packet");
    auto p = Packet(s[4 .. len]);
    s = s[len .. $];
    return p;
}

/// Decodes the hexadecimal length.
size_t packetLength(const(ubyte)[] four)
{
    auto b = fromHex(cast(const(char)[]) four);
    return (b[0] << 8) | b[1];
}

unittest
{
    const(ubyte)[] s = pkt("hi\n") ~ cast(ubyte[]) flushPkt.dup;
    assert(readPacket(s).data == cast(const(ubyte)[]) "hi\n");
    assert(readPacket(s).flush && s.length == 0);
}

/// Collects channel 1, ignores progress and raises channel 3 errors.
ubyte[] sideBand(const(ubyte)[] s)
{
    auto result = appender!(ubyte[]);
    while (s.length)
    {
        auto p = readPacket(s);
        if (p.flush || p.data.length == 0) continue;
        auto text = cast(const(char)[]) p.data;
        if (p.data[0] == 1) result.put(p.data[1 .. $]);
        else if (p.data[0] == 3) throw new GitError("remote: " ~ text[1 .. $].idup);
        else if (text.length > 4 && text[0 .. 4] == "ERR ") throw new GitError("remote: " ~ text[4 .. $].idup);
    }
    return result[];
}
