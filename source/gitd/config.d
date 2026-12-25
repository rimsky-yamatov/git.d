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
