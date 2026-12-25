module gitd.objects;

import std.algorithm, std.array, std.conv, std.file, std.path, std.string;
import gitd.util, gitd.repo, gitd.pack;

/// Path of the loose object with this id.
string loosePath(Repo r, string id)
{
    return buildPath(r.gitDir, "objects", id[0 .. 2], id[2 .. $]);
}
