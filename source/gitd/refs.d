module gitd.refs;

import std.algorithm, std.array, std.file, std.path, std.string;
import gitd.util, gitd.repo;

/// Rejects names git would not accept.
void checkRefName(string name)
{
    bool bad = name.length == 0 || name.startsWith("/") || name.endsWith("/") || name.endsWith(".")
        || name.canFind("..") || name.canFind("//") || name.canFind("@{") || name.startsWith("-");
    foreach (char c; name)
        if (c <= ' ' || c == 127 || "~^:?*[\\".indexOf(c) >= 0) bad = true;
    foreach (part; name.split("/"))
        if (part.startsWith(".") || part.endsWith(".lock")) bad = true;
    enforceGit(!bad, "'" ~ name ~ "' is not a valid ref name");
}

unittest
{
    import std.exception : assertThrown;
    checkRefName("refs/heads/feature/x");
    assertThrown!GitError(checkRefName("refs/heads/../x"));
    assertThrown!GitError(checkRefName("a b"));
}
