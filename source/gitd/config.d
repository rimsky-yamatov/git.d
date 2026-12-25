module gitd.config;

import std.algorithm, std.array, std.string;
import gitd.util;

/// One "section.subsection.key = value" setting.
struct Entry
{
    string key;
    string value;
}

/// Turns the inside of [section "sub"] into a key prefix.
string sectionName(string header)
{
    auto q = header.indexOf('"');
    if (q < 0) return header.strip.toLower;
    auto sub = header[q + 1 .. header.lastIndexOf('"')];
    return header[0 .. q].strip.toLower ~ "." ~ sub.replace(`\"`, `"`).replace(`\\`, `\`);
}

/// Removes quotes, escapes and trailing comments from a raw value.
string parseValue(string raw)
{
    auto r = appender!string;
    bool quoted;
    auto s = raw.strip;
    for (size_t i; i < s.length; i++)
    {
        char c = s[i];
        if (c == '"') quoted = !quoted;
        else if (c == '\\' && i + 1 < s.length)
        {
            c = s[++i];
            r.put(c == 'n' ? '\n' : c == 't' ? '\t' : c);
        }
        else if (!quoted && (c == '#' || c == ';')) break;
        else r.put(c);
    }
    return r[].stripRight;
}

/// Parses the text of a config file.
Entry[] parseConfig(string text)
{
    Entry[] result;
    string section;
    foreach (line; text.splitLines)
    {
        auto s = line.strip;
        if (s.length == 0 || s[0] == '#' || s[0] == ';') continue;
        if (s[0] == '[')
        {
            auto end = s.lastIndexOf(']');
            enforceGit(end > 0, "bad config line: " ~ s);
            section = sectionName(s[1 .. end]);
            continue;
        }
        auto eq = s.indexOf('=');
        auto name = (eq < 0 ? s : s[0 .. eq]).strip.toLower;
        result ~= Entry(section ~ "." ~ name, eq < 0 ? "true" : parseValue(s[eq + 1 .. $]));
    }
    return result;
}

unittest
{
    auto e = parseConfig("[core]\n\tbare = false # no\n[remote \"origin\"]\nurl=\"a#b\"\n");
    assert(e == [Entry("core.bare", "false"), Entry("remote.origin.url", "a#b")]);
}

/// Splits a key into its header line and variable name.
void splitKey(string key, out string header, out string name)
{
    auto first = key.indexOf('.');
    auto last = key.lastIndexOf('.');
    enforceGit(first > 0, "key does not contain a section: " ~ key);
    name = key[last + 1 .. $];
    if (first == last) header = "[" ~ key[0 .. first] ~ "]";
    else
    {
        auto sub = key[first + 1 .. last].replace(`\`, `\\`).replace(`"`, `\"`);
        header = "[" ~ key[0 .. first] ~ " \"" ~ sub ~ "\"]";
    }
}

/// Returns text with key set to value.
string setConfig(string text, string key, string value)
{
    string header, name;
    splitKey(key, header, name);
    enforceGit(value.indexOf('\n') < 0 && header.indexOf('\n') < 0, "newline in config");
    auto escaped = value.replace(`\`, `\\`).replace(`"`, `\"`);
    if (value.indexOf('#') >= 0 || value.indexOf(';') >= 0 || value != value.strip)
        escaped = `"` ~ escaped ~ `"`;
    auto line = "\t" ~ name ~ " = " ~ escaped;
    auto lines = text.splitLines;
    bool inSection;
    ptrdiff_t insertAt = -1;
    foreach (i, l; lines)
    {
        auto s = l.strip;
        if (s.startsWith("["))
        {
            inSection = sectionName(s[1 .. s.lastIndexOf(']')]) == sectionName(header[1 .. $ - 1]);
            if (inSection) insertAt = i + 1;
        }
        else if (inSection)
        {
            insertAt = i + 1;
            auto eq = s.indexOf('=');
            if (eq > 0 && s[0 .. eq].strip.toLower == name.toLower)
            {
                lines[i] = line;
                return lines.join("\n") ~ "\n";
            }
        }
    }
    if (insertAt < 0) lines ~= [header, line];
    else lines = lines[0 .. insertAt] ~ line ~ lines[insertAt .. $];
    return lines.join("\n") ~ "\n";
}

unittest
{
    auto t = setConfig("", "remote.origin.url", "u1");
    t = setConfig(t, "remote.origin.url", "u2");
    assert(parseConfig(t) == [Entry("remote.origin.url", "u2")]);
}
