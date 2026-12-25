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

/// Initialises dir, fetches everything and checks out the remote HEAD.
void cloneInto(string url, string dir, bool bare)
{
    auto repo = initRepo(dir, "main", bare);
    string clean, credentials;
    clean = url.startsWith("http") ? stripCredentials(url, credentials) : url;
    putConfig(repo, "remote.origin.url", clean);
    if (!bare) putConfig(repo, "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*");
    auto advert = fetchObjects(repo, url);
    if (bare)
    {
        foreach (name, id; advert.refs)
            if (name.startsWith("refs/heads/") || name.startsWith("refs/tags/")) updateRef(repo, name, id);
    }
    else updateTracking(repo, "origin", advert);
    auto head = advert.headTarget;
    if (head is null) head = "refs/heads/main";
    enforceGit(head.startsWith("refs/heads/"), "unexpected remote HEAD");
    setSymbolic(repo, "HEAD", head);
    auto id = head in advert.refs;
    if (!id)
    {
        stderr.writeln("warning: you appear to have cloned an empty repository.");
        return;
    }
    if (bare) return;
    auto branch = head[11 .. $];
    updateRef(repo, head, *id);
    setSymbolic(repo, "refs/remotes/origin/HEAD", "refs/remotes/origin/" ~ branch);
    putConfig(repo, "branch." ~ branch ~ ".remote", "origin");
    putConfig(repo, "branch." ~ branch ~ ".merge", head);
    switchFiles(repo, null, commitFiles(repo, *id));
}

int cmdPush(string[] args)
{
    auto force = takeFlag(args, "-f", "--force");
    auto upstream = takeFlag(args, "-u", "--set-upstream");
    auto remove_ = takeFlag(args, "-d", "--delete");
    auto tags = takeFlag(args, "--tags");
    auto rest = operands(args);
    auto repo = openRepo();
    auto name = rest.length ? rest[0] : "origin";
    auto specs = rest.length > 1 ? rest[1 .. $] : null;
    if (!specs.length && !tags)
    {
        enforceGit(currentBranch(repo) !is null, "you are not currently on a branch");
        specs = [currentBranch(repo)];
    }
    RefUpdate[] updates;
    foreach (spec; specs) updates ~= parseRefspec(repo, spec, force, remove_);
    if (tags)
        foreach (tag, id; listRefs(repo, "refs/tags/")) updates ~= RefUpdate(tag, id, force);
    auto done = pushRefs(repo, remoteUrl(repo, name), updates);
    if (!done.length) stderr.writeln("Everything up-to-date");
    foreach (u; done)
    {
        stderr.writeln(u.newId is null ? " - [deleted] " : "   " ~ u.newId[0 .. 7] ~ " -> ", u.name);
        if (!u.name.startsWith("refs/heads/") || getConfig(repo, "remote." ~ name ~ ".url") is null) continue;
        auto tracking = "refs/remotes/" ~ name ~ "/" ~ u.name[11 .. $];
        if (u.newId is null) deleteRef(repo, tracking);
        else updateRef(repo, tracking, u.newId);
    }
    if (upstream)
        foreach (u; updates)
            if (u.newId !is null && u.name.startsWith("refs/heads/"))
            {
                auto branch = u.name[11 .. $];
                putConfig(repo, "branch." ~ branch ~ ".remote", name);
                putConfig(repo, "branch." ~ branch ~ ".merge", u.name);
            }
    return 0;
}

shared static this() { register("push", "push [-f] [-u] [-d] [--tags] [<remote> [<refspec>...]]", &cmdPush); }

/// Turns "[+]src[:dst]" into a ref update.
RefUpdate parseRefspec(Repo repo, string spec, bool force, bool remove_)
{
    if (spec.startsWith("+")) { force = true; spec = spec[1 .. $]; }
    auto colon = spec.indexOf(':');
    auto src = colon < 0 ? spec : spec[0 .. colon];
    auto dst = colon < 0 ? spec : spec[colon + 1 .. $];
    if (remove_) src = "";
    if (dst == "HEAD") dst = currentBranch(repo);
    enforceGit(dst.length > 0, "bad refspec: " ~ spec);
    if (!dst.startsWith("refs/"))
        dst = (resolveRef(repo, "refs/tags/" ~ dst) !is null ? "refs/tags/" : "refs/heads/") ~ dst;
    checkRefName(dst);
    return RefUpdate(dst, src.length ? revParse(repo, src) : null, force);
}

int cmdPull(string[] args)
{
    auto ffOnly = takeFlag(args, "--ff-only");
    auto rest = operands(args);
    auto repo = openRepo();
    needWorkTree(repo);
    auto current = currentBranch(repo);
    enforceGit(current !is null, "you are not currently on a branch");
    auto name = rest.length ? rest[0] : getConfig(repo, "branch." ~ current ~ ".remote", "origin");
    auto branch = rest.length > 1 ? rest[1]
        : getConfig(repo, "branch." ~ current ~ ".merge", "refs/heads/" ~ current).chompPrefix("refs/heads/");
    auto advert = fetchObjects(repo, remoteUrl(repo, name));
    updateTracking(repo, name, advert);
    auto id = ("refs/heads/" ~ branch) in advert.refs;
    enforceGit(id !is null, "couldn't find remote ref " ~ branch);
    if (ffOnly)
    {
        auto head = resolveRef(repo, "HEAD");
        enforceGit(head is null || isAncestor(repo, head, *id) || isAncestor(repo, *id, head),
            "not possible to fast-forward, aborting");
    }
    return mergeCommit(repo, *id, "remote-tracking branch '" ~ name ~ "/" ~ branch ~ "'", false);
}

shared static this() { register("pull", "pull [--ff-only] [<remote> [<branch>]]", &cmdPull); }
