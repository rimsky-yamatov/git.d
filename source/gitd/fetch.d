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

/// Fetches objects for all advertised branches and tags.
Advert fetchObjects(Repo r, string url)
{
    auto conn = connect(url, "git-upload-pack");
    scope (success) conn.close();
    auto advert = conn.advertise();
    bool[string] wants;
    foreach (name, id; advert.refs)
        if ((name == "HEAD" || name.startsWith("refs/heads/") || name.startsWith("refs/tags/"))
            && !hasObject(r, id)) wants[id] = true;
    if (wants.length == 0) return advert;
    enforceGit(advert.caps.canFind("side-band-64k"), "server lacks side-band-64k");
    auto response = conn.exchange(uploadRequest(wants.keys, haveList(r)));
    auto packData = sideBand(skipAcks(response));
    storePack(r.gitDir, packData, id => readObject(r, id));
    return advert;
}

/// Drops the leading ACK and NAK packets.
const(ubyte)[] skipAcks(const(ubyte)[] s)
{
    while (s.length)
    {
        auto rest = s;
        auto p = readPacket(rest);
        auto text = cast(const(char)[]) p.data;
        if (!p.flush && !text.startsWith("ACK ") && !text.startsWith("NAK")) break;
        s = rest;
    }
    return s;
}

/// Maps remote branches under refs/remotes/<remote>/ and copies tags.
void updateTracking(Repo r, string remote, Advert advert)
{
    foreach (name, id; advert.refs)
    {
        if (name.startsWith("refs/heads/"))
            updateRef(r, "refs/remotes/" ~ remote ~ "/" ~ name[11 .. $], id);
        else if (name.startsWith("refs/tags/") && resolveRef(r, name) is null)
            updateRef(r, name, id);
    }
}
