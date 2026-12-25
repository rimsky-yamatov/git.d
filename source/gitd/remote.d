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

int cmdRemote(string[] args)
{
    auto verbose = takeFlag(args, "-v");
    auto rest = operands(args);
    auto repo = openRepo();
    if (rest.length == 0)
    {
        import gitd.config : parseConfig;
        foreach (e; parseConfig(readTextOr(buildPath(repo.gitDir, "config"), "")))
        {
            if (!e.key.startsWith("remote.") || !e.key.endsWith(".url")) continue;
            auto name = e.key[7 .. $ - 4];
            writeln(verbose ? name ~ "\t" ~ e.value : name);
        }
        return 0;
    }
    enforceGit(rest.length == 3 && ["add", "set-url"].canFind(rest[0]), "usage: remote [add|set-url] <name> <url>");
    checkRefName("refs/remotes/" ~ rest[1]);
    auto exists_ = getConfig(repo, "remote." ~ rest[1] ~ ".url") !is null;
    enforceGit(exists_ == (rest[0] == "set-url"), exists_ ? "remote already exists" : "no such remote");
    putConfig(repo, "remote." ~ rest[1] ~ ".url", rest[2]);
    if (rest[0] == "add")
        putConfig(repo, "remote." ~ rest[1] ~ ".fetch", "+refs/heads/*:refs/remotes/" ~ rest[1] ~ "/*");
    return 0;
}

shared static this() { register("remote", "remote [-v] [add|set-url <name> <url>]", &cmdRemote); }

int cmdFetch(string[] args)
{
    auto rest = operands(args);
    auto repo = openRepo();
    auto name = rest.length ? rest[0] : "origin";
    auto advert = fetchObjects(repo, remoteUrl(repo, name));
    updateTracking(repo, name, advert);
    return 0;
}

shared static this() { register("fetch", "fetch [<remote>]", &cmdFetch); }

int cmdClone(string[] args)
{
    auto bare = takeFlag(args, "--bare");
    auto rest = operands(args);
    enforceGit(rest.length == 1 || rest.length == 2, "usage: clone [--bare] <repository> [<dir>]");
    auto url = rest[0];
    if (exists(url)) url = absolutePath(url);
    auto dir = rest.length == 2 ? rest[1] : defaultDirectory(rest[0], bare);
    enforceGit(!exists(dir) || (isDir(dir) && dirEntries(dir, SpanMode.shallow).empty),
        "destination path '" ~ dir ~ "' already exists and is not an empty directory");
    stderr.writeln("Cloning into '", dir, "'...");
    bool created = !exists(dir);
    scope (failure) if (created && exists(dir)) rmdirRecurse(dir);
    cloneInto(url, dir, bare);
    return 0;
}

shared static this() { register("clone", "clone [--bare] <repository> [<dir>]", &cmdClone); }

/// "https://host/a/repo.git" becomes "repo".
string defaultDirectory(string url, bool bare)
{
    auto s = url.stripRight("/");
    s = s.chomp("/.git");
    auto at = max(s.lastIndexOf('/'), s.lastIndexOf(':'));
    s = s[at + 1 .. $].chomp(".git");
    enforceGit(s.length && s != "." && s != "..", "cannot guess directory name");
    return bare ? s ~ ".git" : s;
}

unittest
{
    assert(defaultDirectory("https://h/a/repo.git", false) == "repo");
    assert(defaultDirectory("git@h:repo", true) == "repo.git");
}
