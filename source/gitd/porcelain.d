module gitd.porcelain;

import std.algorithm, std.array, std.conv, std.file, std.path, std.stdio, std.string;
import gitd.util, gitd.repo, gitd.cli, gitd.objects, gitd.refs, gitd.revision, gitd.index,
    gitd.worktree, gitd.diff, gitd.merge, gitd.plumbing;

int cmdAdd(string[] args)
{
    auto all = takeFlag(args, "-A", "--all");
    auto rest = operands(args);
    auto repo = openRepo();
    needWorkTree(repo);
    if (all && !rest.length) rest = [repo.workTree];
    enforceGit(rest.length > 0, "nothing specified, nothing added");
    auto entries = loadIndex(repo);
    auto files = listWorkFiles(repo);
    foreach (arg; rest)
    {
        auto spec = repoPath(repo, arg);
        auto present = files.filter!(f => underSpec(f, spec)).array;
        auto gone = entries.filter!(e => underSpec(e.path, spec) && !present.canFind(e.path))
            .map!(e => e.path).array;
        enforceGit(present.length || gone.length || spec == "",
            "pathspec '" ~ arg ~ "' did not match any files");
        foreach (g; gone) removePath(entries, g);
        foreach (f; present) putEntry(entries, entryFor(repo, f, true));
    }
    saveIndex(repo, entries);
    return 0;
}

shared static this() { register("add", "add [-A] <path>...", &cmdAdd); }
