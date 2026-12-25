module gitd.ignore;

import std.algorithm, std.array, std.path, std.string;
import gitd.util;

/// One line of a .gitignore file.
struct Pattern
{
    string glob;
    string base;
    bool negated;
    bool dirOnly;
    bool anchored;
}

/// Parses the patterns of a file located in directory base ("" or "a/b/").
Pattern[] parseIgnore(string text, string base = "")
{
    Pattern[] result;
    foreach (line; text.splitLines)
    {
        auto s = line.stripRight;
        if (s.length == 0 || s[0] == '#') continue;
        Pattern p;
        p.base = base;
        if (s[0] == '!') { p.negated = true; s = s[1 .. $]; }
        if (s.endsWith("/")) { p.dirOnly = true; s = s[0 .. $ - 1]; }
        p.anchored = s.indexOf('/') >= 0;
        if (s.startsWith("/")) s = s[1 .. $];
        p.glob = s;
        if (s.length) result ~= p;
    }
    return result;
}

/// Handles the inside of [abc], [a-z] and [!x].
bool matchClass(string set, char c)
{
    bool negate = set.length && (set[0] == '!' || set[0] == '^');
    if (negate) set = set[1 .. $];
    bool hit;
    for (size_t i; i < set.length; i++)
    {
        if (i + 2 < set.length && set[i + 1] == '-')
        {
            hit |= c >= set[i] && c <= set[i + 2];
            i += 2;
        }
        else hit |= set[i] == c;
    }
    return hit != negate;
}

/// Wildcard matching where * stops at slashes and ** does not.
bool wildMatch(string pat, string s)
{
    if (pat.length == 0) return s.length == 0;
    if (pat.startsWith("**/"))
    {
        if (wildMatch(pat[3 .. $], s)) return true;
        foreach (i, char c; s)
            if (c == '/' && wildMatch(pat[3 .. $], s[i + 1 .. $])) return true;
        return false;
    }
    if (pat == "**") return true;
    if (pat[0] == '*')
    {
        foreach (i; 0 .. s.length + 1)
        {
            if (wildMatch(pat[1 .. $], s[i .. $])) return true;
            if (i < s.length && s[i] == '/') break;
        }
        return false;
    }
    if (s.length == 0) return false;
    if (pat[0] == '?') return s[0] != '/' && wildMatch(pat[1 .. $], s[1 .. $]);
    if (pat[0] == '[')
    {
        auto end = pat.indexOf(']', 2);
        if (end > 0) return matchClass(pat[1 .. end], s[0]) && wildMatch(pat[end + 1 .. $], s[1 .. $]);
    }
    if (pat[0] == '\\' && pat.length > 1) pat = pat[1 .. $];
    return pat[0] == s[0] && wildMatch(pat[1 .. $], s[1 .. $]);
}

unittest
{
    assert(wildMatch("*.o", "a.o"));
    assert(!wildMatch("*.o", "d/a.o"));
    assert(wildMatch("**/x", "a/b/x"));
    assert(wildMatch("a[0-9]?", "a1z"));
}

/// The last matching pattern wins.
bool isIgnored(const Pattern[] patterns, string path, bool isDir)
{
    bool ignored;
    foreach (p; patterns)
    {
        if (p.dirOnly && !isDir) continue;
        if (!path.startsWith(p.base)) continue;
        auto rel = path[p.base.length .. $];
        auto target = p.anchored ? rel : baseName(rel);
        if (wildMatch(p.glob, target)) ignored = !p.negated;
    }
    return ignored;
}

unittest
{
    auto p = parseIgnore("*.log\n!keep.log\nbuild/\n");
    assert(isIgnored(p, "a/x.log", false));
    assert(!isIgnored(p, "keep.log", false));
    assert(isIgnored(p, "build", true));
    assert(!isIgnored(p, "build", false));
}
