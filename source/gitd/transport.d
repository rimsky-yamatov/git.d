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
