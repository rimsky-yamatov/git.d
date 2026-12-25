module gitd.diff;

import std.algorithm, std.array, std.format, std.string;

/// Splits into lines that keep their newline.
string[] splitKeep(string s)
{
    string[] r;
    size_t start;
    foreach (i, char c; s)
        if (c == '\n') { r ~= s[start .. i + 1]; start = i + 1; }
    if (start < s.length) r ~= s[start .. $];
    return r;
}

/// For each line of a, the index of the matching line in b or -1.
int[] matchLines(const string[] a, const string[] b)
{
    int n = cast(int) a.length, m = cast(int) b.length, max = n + m;
    auto match = new int[n];
    match[] = -1;
    if (max == 0) return match;
    auto v = new int[2 * max + 3];
    int[][] trace;
    int off = max + 1, found = -1;
    for (int d = 0; d <= max && found < 0; d++)
    {
        for (int k = -d; k <= d; k += 2)
        {
            int x = (k == -d || (k != d && v[off + k - 1] < v[off + k + 1]))
                ? v[off + k + 1] : v[off + k - 1] + 1;
            int y = x - k;
            while (x < n && y < m && a[x] == b[y]) { x++; y++; }
            v[off + k] = x;
            if (x >= n && y >= m) { found = d; break; }
        }
        trace ~= v[off - d .. off + d + 1].dup;
    }
    int x = n, y = m;
    for (int d = found; d > 0; d--)
    {
        auto prev = trace[d - 1];
        int at(int k) { return prev[k + d - 1]; }
        int k = x - y;
        bool down = k == -d || (k != d && at(k - 1) < at(k + 1));
        int pk = down ? k + 1 : k - 1;
        int px = at(pk), py = px - pk;
        int sx = down ? px : px + 1, sy = sx - k;
        while (x > sx && y > sy) match[--x] = --y;
        x = px;
        y = py;
    }
    while (x > 0 && y > 0) match[--x] = --y;
    return match;
}

unittest
{
    assert(matchLines(["a", "b", "c"], ["a", "c", "d"]) == [0, -1, 1]);
    assert(matchLines([], ["x"]).length == 0);
}

/// One output line: ' ' kept, '-' removed, '+' added.
struct Edit
{
    char kind;
    string line;
}

/// Turns the matches into a sequence of edits.
Edit[] editScript(const string[] a, const string[] b)
{
    auto match = matchLines(a, b);
    Edit[] r;
    size_t j;
    foreach (i, line; a)
    {
        if (match[i] < 0) { r ~= Edit('-', line); continue; }
        while (j < match[i]) r ~= Edit('+', b[j++]);
        r ~= Edit(' ', line);
        j++;
    }
    while (j < b.length) r ~= Edit('+', b[j++]);
    return r;
}
