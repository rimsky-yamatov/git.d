module gitd.fetch;

import std.algorithm, std.array, std.string;
import gitd.util, gitd.repo, gitd.objects, gitd.refs, gitd.revision, gitd.pack, gitd.pktline, gitd.transport;

/// Recent local commits offered to the server as common ground.
string[] haveList(Repo r, size_t limit = 512)
{
    bool[string] seen;
    string[] queue, result;
    foreach (id; listRefs(r).byValue)
        if (hasObject(r, id)) queue ~= id;
    while (queue.length && result.length < limit)
    {
        auto id = queue[0];
        queue = queue[1 .. $];
        if (id in seen) continue;
        seen[id] = true;
        auto o = readObject(r, id);
        if (o.type != "commit") continue;
        result ~= id;
        queue ~= parseCommit(o.data).parents;
    }
    return result;
}

/// Want lines, a flush, have lines and done.
ubyte[] uploadRequest(string[] wants, string[] haves)
{
    ubyte[] r;
    foreach (i, w; wants)
        r ~= pkt("want " ~ w ~ (i == 0 ? " side-band-64k ofs-delta agent=gitd" : "") ~ "\n");
    r ~= cast(const(ubyte)[]) flushPkt;
    foreach (h; haves) r ~= pkt("have " ~ h ~ "\n");
    return r ~ pkt("done\n");
}
