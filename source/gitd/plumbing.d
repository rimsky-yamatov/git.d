module gitd.plumbing;

import std.algorithm, std.array, std.conv, std.file, std.path, std.stdio, std.string;
import gitd.util, gitd.repo, gitd.cli, gitd.objects, gitd.pack, gitd.refs, gitd.revision,
    gitd.index, gitd.worktree, gitd.merge;

int cmdVersion(string[] args)
{
    writeln("gitd version 0.1.0");
    return 0;
}

shared static this() { register("version", "version", &cmdVersion); }
