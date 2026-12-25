module gitd.transport;

import std.algorithm, std.array, std.file, std.path, std.process, std.string, std.stdio : File;
import gitd.util, gitd.pktline;

/// Refs and capabilities announced by a server.
struct Advert
{
    string[string] refs;
    string[] caps;

    string headTarget() const
    {
        foreach (c; caps)
            if (c.startsWith("symref=HEAD:")) return c[12 .. $];
        return null;
    }
}

/// Reads packets up to the first flush.
Advert parseAdvert(ref const(ubyte)[] s)
{
    Advert a;
    while (true)
    {
        auto p = readPacket(s);
        if (p.flush) break;
        auto line = (cast(const(char)[]) p.data).idup.chomp("\n");
        if (line.startsWith("# service=")) { readPacket(s); continue; }
        if (line.startsWith("ERR ")) throw new GitError("remote: " ~ line[4 .. $]);
        auto nul = line.indexOf('\0');
        if (nul >= 0)
        {
            a.caps = line[nul + 1 .. $].split(" ");
            line = line[0 .. nul];
        }
        enforceGit(line.length > 41 && isHexId(line[0 .. 40]), "bad ref advertisement");
        auto name = line[41 .. $];
        if (name != "capabilities^{}" && !name.endsWith("^{}")) a.refs[name] = line[0 .. 40];
    }
    return a;
}

unittest
{
    auto id = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391";
    const(ubyte)[] s = pkt(id ~ " HEAD\0side-band-64k symref=HEAD:refs/heads/main\n") ~ cast(ubyte[]) "0000".dup;
    auto a = parseAdvert(s);
    assert(a.refs["HEAD"] == id && a.headTarget == "refs/heads/main");
}

/// One conversation with upload-pack or receive-pack.
interface Connection
{
    Advert advertise();
    ubyte[] exchange(const(ubyte)[] request);
    void close();
}
