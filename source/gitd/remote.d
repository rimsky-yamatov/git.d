module gitd.remote;

import std.algorithm, std.array, std.file, std.path, std.stdio, std.string;
import gitd.util, gitd.repo, gitd.cli, gitd.objects, gitd.refs, gitd.revision, gitd.worktree,
    gitd.transport, gitd.fetch, gitd.push, gitd.porcelain;

/// URL of a configured remote, or the argument itself.
string remoteUrl(Repo repo, string name)
{
    return getConfig(repo, "remote." ~ name ~ ".url", name);
}

int cmdLsRemote(string[] args)
{
    auto rest = operands(args);
    enforceGit(rest.length == 1, "usage: ls-remote <repository>");
    string url = rest[0];
    if (!exists(url) && url.indexOf(':') < 0) url = remoteUrl(openRepo(), url);
    auto conn = connect(url, "git-upload-pack");
    scope (success) conn.close();
    auto advert = conn.advertise();
    foreach (name; advert.refs.keys.sort) writeln(advert.refs[name], "\t", name);
    return 0;
}

shared static this() { register("ls-remote", "ls-remote <repository>", &cmdLsRemote); }
