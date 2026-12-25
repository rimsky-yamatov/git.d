module gitd.transport;

import std.algorithm, std.array, std.file, std.path, std.process, std.string, std.stdio : File;
import gitd.util, gitd.pktline;

/// Refs and capabilities announced by a server.
struct Advert
{
    string[string] refs;
    string[] caps;

    string headTarget() const
    {
        foreach (c; caps)
            if (c.startsWith("symref=HEAD:")) return c[12 .. $];
        return null;
    }
}

/// Reads packets up to the first flush.
Advert parseAdvert(ref const(ubyte)[] s)
{
    Advert a;
    while (true)
    {
        auto p = readPacket(s);
        if (p.flush) break;
        auto line = (cast(const(char)[]) p.data).idup.chomp("\n");
        if (line.startsWith("# service=")) { readPacket(s); continue; }
        if (line.startsWith("ERR ")) throw new GitError("remote: " ~ line[4 .. $]);
        auto nul = line.indexOf('\0');
        if (nul >= 0)
        {
            a.caps = line[nul + 1 .. $].split(" ");
            line = line[0 .. nul];
        }
        enforceGit(line.length > 41 && isHexId(line[0 .. 40]), "bad ref advertisement");
        auto name = line[41 .. $];
        if (name != "capabilities^{}" && !name.endsWith("^{}")) a.refs[name] = line[0 .. 40];
    }
    return a;
}

unittest
{
    auto id = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391";
    const(ubyte)[] s = pkt(id ~ " HEAD\0side-band-64k symref=HEAD:refs/heads/main\n") ~ cast(ubyte[]) "0000".dup;
    auto a = parseAdvert(s);
    assert(a.refs["HEAD"] == id && a.headTarget == "refs/heads/main");
}

/// One conversation with upload-pack or receive-pack.
interface Connection
{
    Advert advertise();
    ubyte[] exchange(const(ubyte)[] request);
    void close();
}

/// Speaks to a local or ssh server over its standard streams.
final class ProcessConnection : Connection
{
    private ProcessPipes pipes;
    private bool done;

    this(string[] command)
    {
        pipes = pipeProcess(command, Redirect.stdin | Redirect.stdout);
    }

    private ubyte[] readExactly(size_t n)
    {
        auto buf = new ubyte[n];
        size_t got;
        while (got < n)
        {
            auto part = pipes.stdout.rawRead(buf[got .. $]);
            enforceGit(part.length > 0, "the remote end hung up unexpectedly");
            got += part.length;
        }
        return buf;
    }

    Advert advertise()
    {
        ubyte[] all;
        while (true)
        {
            auto head = readExactly(4);
            all ~= head;
            auto len = packetLength(head);
            if (len < 4) break;
            all ~= readExactly(len - 4);
        }
        const(ubyte)[] s = all;
        return parseAdvert(s);
    }

    ubyte[] exchange(const(ubyte)[] request)
    {
        pipes.stdin.rawWrite(request);
        pipes.stdin.close();
        done = true;
        auto result = appender!(ubyte[]);
        foreach (chunk; pipes.stdout.byChunk(65536)) result.put(chunk);
        return result[];
    }

    void close()
    {
        if (!done)
        {
            pipes.stdin.rawWrite(flushPkt);
            pipes.stdin.close();
            done = true;
        }
        enforceGit(wait(pipes.pid) == 0, "remote command failed");
    }
}

/// A fresh directory only the current user can access.
string makeTempDir()
{
    import core.sys.posix.stdlib : mkdtemp;
    auto tmpl = (buildPath(tempDir(), "gitd-XXXXXX") ~ "\0").dup;
    enforceGit(mkdtemp(tmpl.ptr) !is null, "cannot create temporary directory");
    return tmpl[0 .. $ - 1].idup;
}

/// Removes user:password@ from a URL and returns it separately.
string stripCredentials(string url, out string credentials)
{
    auto start = url.indexOf("://");
    if (start < 0) return url;
    auto rest = url[start + 3 .. $];
    auto slash = rest.indexOf('/');
    auto host = slash < 0 ? rest : rest[0 .. slash];
    auto at = host.lastIndexOf('@');
    if (at < 0) return url;
    credentials = host[0 .. at];
    return url[0 .. start + 3] ~ rest[at + 1 .. $];
}

unittest
{
    string c;
    assert(stripCredentials("https://u:p@host/r.git", c) == "https://host/r.git");
    assert(c == "u:p");
}

/// Stateless smart HTTP.
final class HttpConnection : Connection
{
    private string url, service, credentials;

    this(string address, string serviceName)
    {
        url = stripCredentials(address, credentials).stripRight("/");
        service = serviceName;
        auto token = environment.get("GITD_TOKEN");
        if (!credentials.length && token.length) credentials = "x-access-token:" ~ token;
    }

    private ubyte[] request(string target, string[] extra)
    {
        auto dir = makeTempDir();
        scope (exit) rmdirRecurse(dir);
        auto output = buildPath(dir, "response");
        auto args = ["curl", "-sS", "-L", "-K", "-", "-o", output, "-w", "%{http_code}",
            "-A", "git/gitd"] ~ extra ~ ["--url", target];
        auto p = pipeProcess(args, Redirect.stdin | Redirect.stdout);
        if (credentials.length)
            p.stdin.writeln(`user = "`, credentials.replace(`\`, `\\`).replace(`"`, `\"`), `"`);
        p.stdin.close();
        string status;
        foreach (line; p.stdout.byLine) status ~= line.idup;
        enforceGit(wait(p.pid) == 0, "unable to access '" ~ url ~ "'");
        enforceGit(status != "401" && status != "403",
            "authentication failed for '" ~ url ~ "' (set GITD_TOKEN)");
        enforceGit(status == "200", "HTTP " ~ status ~ " from '" ~ url ~ "'");
        return exists(output) ? readBytes(output) : null;
    }

    Advert advertise()
    {
        const(ubyte)[] s = request(url ~ "/info/refs?service=" ~ service, null);
        enforceGit(s.length > 4 && s[0 .. 4] != "<!DO", "server does not speak smart HTTP");
        return parseAdvert(s);
    }

    ubyte[] exchange(const(ubyte)[] body_)
    {
        auto dir = makeTempDir();
        scope (exit) rmdirRecurse(dir);
        auto file = buildPath(dir, "request");
        write(file, body_);
        return request(url ~ "/" ~ service, [
            "-H", "Content-Type: application/x-" ~ service ~ "-request",
            "-H", "Accept: application/x-" ~ service ~ "-result",
            "--data-binary", "@" ~ file]);
    }

    void close() {}
}

/// Single-quotes a string for a POSIX shell.
string shellQuote(string s)
{
    return "'" ~ s.replace("'", `'\''`) ~ "'";
}

/// Supports http(s), ssh URLs, scp syntax, file URLs and local paths.
Connection connect(string url, string service)
{
    if (url.startsWith("http://") || url.startsWith("https://"))
        return new HttpConnection(url, service);
    if (url.startsWith("file://")) url = url[7 .. $];
    else if (url.startsWith("ssh://"))
    {
        auto rest = url[6 .. $];
        auto slash = rest.indexOf('/');
        enforceGit(slash > 0, "bad ssh URL");
        auto host = rest[0 .. slash];
        string[] port;
        auto colon = host.lastIndexOf(':');
        if (colon > 0) { port = ["-p", host[colon + 1 .. $]]; host = host[0 .. colon]; }
        return sshConnect(host, port, rest[slash .. $], service);
    }
    else if (!exists(url) && url.indexOf(':') > 0)
    {
        auto colon = url.indexOf(':');
        return sshConnect(url[0 .. colon], null, url[colon + 1 .. $], service);
    }
    enforceGit(exists(url), "'" ~ url ~ "' does not appear to be a git repository");
    return new ProcessConnection([service, absolutePath(url)]);
}

/// Runs the service on a remote host; refuses option-like host names.
Connection sshConnect(string host, string[] port, string path, string service)
{
    enforceGit(host.length && host[0] != '-', "strange hostname blocked: " ~ host);
    auto ssh = environment.get("GIT_SSH", "ssh");
    return new ProcessConnection([ssh] ~ port ~ [host, service ~ " " ~ shellQuote(path)]);
}
