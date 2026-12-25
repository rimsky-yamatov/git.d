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
