import QtQuick
import qs.tests
import ".."

// Delivery step 5, the pure parts: ServeRules (serve configs — proxy, TCP, Funnel on and off,
// paths, empty, unknown fields —, preconditions, every argv, intents planned against a fresh
// config), CertRules, LockRules (lock status variants), NetworkExitRules (the table's decisions).
TestCase {
    id: suite
    suiteName: "tailscale: serve, certificates, lock, exit node per network"

    function fixture(name) {
        const view = Qt.createQmlObject("import Quickshell.Io\nFileView { blockLoading: true }", suite, "fixture");
        view.path = Qt.resolvedUrl("../../fixtures/" + name);
        const text = view.text();
        view.destroy();
        if (!text)
            fail("fixture " + name + " is empty or missing");
        return text;
    }

    function same(actual, expected, message) {
        assertEqual(JSON.stringify(actual), JSON.stringify(expected), message);
    }

    function run() {
        configs();
        preconditions();
        plans();
        perPort();
        otherConfigs();
        afterPublic();
        certificates();
        lock();
        networkExit();
    }

    readonly property var serveStatus: TailscaleRules.parseStatus(fixture("status-serve.json"))
    readonly property var plainStatus: TailscaleRules.parseStatus(fixture("status-running.json"))
    readonly property var prefs: TailscaleRules.parsePrefs(fixture("prefs-running.json"))

    function configs() {
        const empty = ServeRules.parseConfig(fixture("serve-empty.json"));
        same([empty.ok, empty.empty, empty.entries.length, empty.funnelOn], [true, true, 0, false], "empty config: nothing shared");
        same(ServeRules.parseConfig("").ok, true, "no output: empty");
        same(ServeRules.parseConfig("[1]").ok, false, "a list: not ok");
        same(ServeRules.parseConfig("{nope").ok, false, "not JSON: not ok");

        const proxy = ServeRules.parseConfig(fixture("serve-proxy.json"));
        same(proxy.entries.map(entry => [entry.type, entry.port, entry.mount, entry.what, entry.funnel]),
             [["https", 443, "/", "proxy", false], ["https", 443, "/api", "proxy", false]], "proxy: two mounts on 443");
        same(proxy.entries.map(entry => entry.url), ["https://self.example-tailnet.ts.net/", "https://self.example-tailnet.ts.net/api"], "proxy: links without :443");
        assertEqual(ServeRules.targetLabel(proxy.entries[0]), "port 3000", "a local proxy is named by its port");

        const funnel = ServeRules.parseConfig(fixture("serve-funnel.json"));
        same(funnel.entries.map(entry => [entry.port, entry.what, entry.funnel]), [[443, "proxy", true], [8443, "text", false]], "funnel: on for 443, off (false) for 8443");
        assert(funnel.funnelOn, "funnel: on somewhere");
        assertEqual(funnel.entries[1].url, "https://self.example-tailnet.ts.net:8443/", "a port other than 443 is in the link");

        const tcp = ServeRules.parseConfig(fixture("serve-tcp.json"));
        same(tcp.entries.map(entry => [entry.type, entry.port, entry.target]), [["tcp", 2222, "127.0.0.1:22"], ["tls-terminated-tcp", 5432, "127.0.0.1:5432"]], "TCP forwarders");
        same(ServeRules.entriesFor(tcp, serveStatus)[0].urls.slice(0, 2), ["self.example-tailnet.ts.net:2222", "100.64.0.1:2222"], "a forwarder's names to copy, with the port");

        const paths = ServeRules.parseConfig(fixture("serve-path.json"));
        assert(paths.entries.length === 2 && paths.entries.every(entry => entry.what === "path"), "path entries listed as paths");

        const rich = ServeRules.parseConfig(fixture("serve-rich.json"));
        assert(rich.ok, "unknown fields are ignored");
        same([rich.foreground, rich.services], [1, 1], "foreground sessions and services counted, not listed");
        assert(rich.entries.some(entry => entry.type === "http" && entry.port === 80 && entry.url === "http://self.example-tailnet.ts.net/"), "an HTTP listener");
        assert(rich.entries.some(entry => entry.what === "redirect"), "a redirect is shown as one");
        same(ServeRules.parseConfig({ Web: { "__proto__": { Handlers: {} } }, TCP: { "0": { HTTPS: true }, "x": 1 } }).entries, [], "garbage keys dropped");
    }

    function preconditions() {
        const ready = ServeRules.preconditions(serveStatus, prefs);
        same([ready.connected, ready.https, ready.magicDns, ready.funnelAllowed, ready.canFunnel, ready.funnelPorts], [true, true, true, true, true, [443, 8443, 10000]],
             "the serve fixture: all there");
        const plain = ServeRules.preconditions(plainStatus, prefs);
        same(plain.problems.map(problem => problem.kind), ["https"], "real status: HTTPS certificates off");
        assertEqual(plain.problems[0].url, ServeRules.adminDnsUrl, "with the web console's DNS page");
        same(ServeRules.preconditions(null, null).problems.map(problem => problem.kind), ["not-connected"], "nothing read: not connected");
        const shields = ServeRules.preconditions(serveStatus, Object.assign({}, prefs, { shieldsUp: true }));
        same([shields.canFunnel, shields.funnelProblems.map(problem => problem.kind)], [false, ["shields-up"]], "shields up: no Funnel");
        const noFunnel = Object.assign({}, serveStatus, { self: Object.assign({}, serveStatus.self, { caps: ["https"] }) });
        same(ServeRules.preconditions(noFunnel, prefs).funnelProblems.map(problem => problem.kind), ["funnel"], "no funnel attribute");
        same(ServeRules.funnelPorts(["https://tailscale.com/cap/funnel-ports?ports=443,8000-8002"]), [443, 8000, 8001, 8002], "port ranges");
        same(ServeRules.funnelPorts(["https://evil.example/cap/funnel-ports?ports=1"]), [], "another capability's ports are not taken");
    }

    function plans() {
        const empty = ServeRules.parseConfig("{}");
        same(ServeRules.addPlan(empty, { kind: "proxy", port: 443, localPort: "3000", path: "" }, serveStatus, prefs).argv,
             ["tailscale", "serve", "--bg", "--yes", "--https=443", "http://127.0.0.1:3000"], "share port 3000");
        same(ServeRules.addPlan(empty, { kind: "proxy", port: 8443, localPort: 8080, path: "app", funnel: true }, serveStatus, prefs).argv,
             ["tailscale", "funnel", "--bg", "--yes", "--https=8443", "--set-path=/app", "http://127.0.0.1:8080"], "with a path, on the internet");
        same(ServeRules.addPlan(empty, { kind: "tcp", port: 2222, localPort: 22 }, serveStatus, prefs).argv,
             ["tailscale", "serve", "--bg", "--yes", "--tcp=2222", "tcp://127.0.0.1:22"], "a TCP forward");
        const refused = (config, intent, status, expected, message) => {
            const plan = ServeRules.addPlan(config, intent, status ?? serveStatus, prefs);
            same([plan.kind, plan.error], ["refused", expected], message);
        };
        refused(empty, { kind: "proxy", port: 443, localPort: "3000; rm" }, null, "Enter a local port", "a local port that is not a number");
        refused(empty, { kind: "proxy", port: 443, localPort: "-1" }, null, "Enter a local port", "never something that reads as an option");
        refused(empty, { kind: "proxy", port: 443, localPort: 3000, path: "/../etc" }, null, "Not a usable path", "a path with ..");
        refused(empty, { kind: "proxy", port: 443, localPort: 3000 }, plainStatus, "HTTPS certificates are off for this tailnet", "HTTPS not enabled: never sent");
        refused(empty, { kind: "proxy", port: 443, localPort: 3000, funnel: true },
                Object.assign({}, serveStatus, { self: Object.assign({}, serveStatus.self, { caps: ["https"] }) }), "Funnel is not allowed for this device", "Funnel not permitted");
        refused(empty, { kind: "proxy", port: 4443, localPort: 3000, funnel: true }, null, "Funnel works on port 443, 8443, 10000 only", "a port Funnel does not serve");
        refused(ServeRules.parseConfig(fixture("serve-proxy.json")), { kind: "proxy", port: 443, localPort: 9, path: "/api" }, null, "Already shared", "the same mount again");
        refused(ServeRules.parseConfig(fixture("serve-tcp.json")), { kind: "proxy", port: 2222, localPort: 9 }, null, "Port 2222 is in use", "web on a TCP port");
        refused(null, { kind: "proxy", port: 443, localPort: 3000 }, null, "What is shared is not read yet", "config not read");
        refused(empty, { kind: "proxy", port: 443, localPort: 3000 }, TailscaleRules.parseStatus(fixture("status-stopped.json")), "Connect to share", "not connected");
        // A port with Funnel on keeps it when a path is added there
        const funnel = ServeRules.parseConfig(fixture("serve-funnel.json"));
        assertEqual(ServeRules.addPlan(funnel, { kind: "proxy", port: 443, localPort: 5000, path: "/new" }, serveStatus, prefs).argv[1], "funnel",
                    "adding to a port with Funnel on keeps Funnel on");
        // Remove
        same(ServeRules.removePlan(funnel, funnel.entries[0].key, serveStatus).argv, ["tailscale", "serve", "--bg", "--yes", "--https=443", "--set-path=/", "off"], "remove a web entry");
        const tcp = ServeRules.parseConfig(fixture("serve-tcp.json"));
        same(ServeRules.removePlan(tcp, tcp.entries[1].key, serveStatus).argv, ["tailscale", "serve", "--bg", "--yes", "--tls-terminated-tcp=5432", "off"], "remove a forwarder");
        const paths = ServeRules.parseConfig(fixture("serve-path.json"));
        assertEqual(ServeRules.removePlan(paths, paths.entries[0].key, serveStatus).kind, "run", "a path entry can be removed (nothing is read)");
        assertEqual(ServeRules.removePlan(funnel, "https:1:/", serveStatus).kind, "refused", "an entry that is gone");
        // Funnel on / off sends the entry again
        same(ServeRules.funnelPlan(funnel, funnel.entries[0].key, false, serveStatus, prefs).argv,
             ["tailscale", "serve", "--bg", "--yes", "--https=443", "http://127.0.0.1:3000"], "Funnel off: the handler again with serve");
        same(ServeRules.funnelPlan(funnel, funnel.entries[1].key, true, serveStatus, prefs).argv,
             ["tailscale", "funnel", "--bg", "--yes", "--https=8443", "text:hello"], "Funnel on for a text");
        assertEqual(ServeRules.funnelPlan(funnel, funnel.entries[0].key, true, serveStatus, prefs).kind, "nothing", "already on");
        assertEqual(ServeRules.funnelPlan(paths, paths.entries[0].key, true, serveStatus, prefs).error, "Change this one in a terminal", "a path is never sent again");
        same(ServeRules.resetPlan().argv, ["tailscale", "serve", "reset"], "stop all");
        // The words each change says on the shell's password prompt (a run as administrator)
        same([ServeRules.addPlan(empty, { kind: "proxy", port: 443, localPort: "3000", path: "" }, serveStatus, prefs).what,
              ServeRules.addPlan(empty, { kind: "proxy", port: 8443, localPort: 8080, path: "app", funnel: true }, serveStatus, prefs).what,
              ServeRules.addPlan(empty, { kind: "tcp", port: 2222, localPort: 22 }, serveStatus, prefs).what,
              ServeRules.removePlan(funnel, funnel.entries[0].key, serveStatus).what, ServeRules.removePlan(tcp, tcp.entries[1].key, serveStatus).what,
              ServeRules.funnelPlan(funnel, funnel.entries[0].key, false, serveStatus, prefs).what,
              ServeRules.funnelPlan(funnel, funnel.entries[1].key, true, serveStatus, prefs).what, ServeRules.resetPlan().what],
             ["Share a port", "Share a port on the internet", "Share a port", "Stop a share", "Stop a share", "Turn off Funnel", "Turn on Funnel", "Stop every share"],
             "what: each plan's words for the prompt");
        // Planned against what is there now, for the profile clicked in
        assertEqual(ServeRules.planIntent({ action: "remove", key: "x" }, funnel, serveStatus, prefs, "a|b|c", "d|e|f").kind, "changed", "another profile: changed meanwhile");
        assertEqual(ServeRules.planIntent({ action: "funnel", key: funnel.entries[0].key, on: true }, ServeRules.parseConfig("{}"), serveStatus, prefs, "", "").error,
                    "Not shared any more", "removed meanwhile: nothing sent");
        same(ServeRules.mountFor("/a/b/"), { ok: true, mount: "/a/b/", error: "" }, "a mount ending in /");
    }

    // Funnel is per host:PORT (AllowFunnel): making a port public publishes every mount on it, so
    // a port holding anything the module would not send itself is never made public — by Funnel
    // on or by adding a share there — and every refusal comes from the planning (which the retry
    // through pkexec runs again on the config read then)
    function perPort() {
        const self = "self.example-tailnet.ts.net:443";
        const config = (handlers, funnelOn, extraWeb) => ServeRules.parseConfig({
            TCP: { "443": { HTTPS: true } }, Web: Object.assign({ [self]: { Handlers: handlers } }, extraWeb ?? {}),
            AllowFunnel: funnelOn ? { [self]: true } : {}
        });
        const ours = { Proxy: "http://127.0.0.1:3000" };
        const keyOf = (parsed, mount) => parsed.entries.find(entry => entry.mount === mount && entry.host === "self.example-tailnet.ts.net")?.key ?? "";
        const funnelOn = (parsed, mount) => ServeRules.funnelPlan(parsed, keyOf(parsed, mount), true, serveStatus, prefs);
        const addPublic = (parsed, funnel) => ServeRules.addPlan(parsed, { kind: "proxy", port: 443, localPort: 5000, path: "/new", funnel: funnel }, serveStatus, prefs);
        const terminal = (plan, message) => same([plan.kind, plan.error], ["refused", "Change this one in a terminal"], message);

        // The review's case: `/` ours, `/files` a path → Funnel on for `/` refused (root would
        // publish /files)
        const withPath = config({ "/": ours, "/files": { Path: "/srv/share" } });
        terminal(funnelOn(withPath, "/"), "a path on the port: Funnel on refused");
        terminal(addPublic(withPath, true), "a path on the port: adding with Funnel refused");
        assertEqual(addPublic(withPath, false).kind, "run", "… adding without Funnel keeps the port private: allowed");
        terminal(ServeRules.planIntent({ action: "funnel", key: keyOf(withPath, "/"), on: true }, withPath, serveStatus, prefs, "", ""), "… through planIntent too");
        const withPathPublic = config({ "/": ours, "/files": { Path: "/srv/share" } }, true);
        terminal(addPublic(withPathPublic, false), "a public port with a path: adding (public too) refused");
        same(ServeRules.funnelPlan(withPathPublic, keyOf(withPathPublic, "/"), false, serveStatus, prefs).argv,
             ["tailscale", "serve", "--bg", "--yes", "--https=443", "http://127.0.0.1:3000"], "… Funnel off (narrows it) allowed");
        assertEqual(ServeRules.removePlan(withPathPublic, keyOf(withPathPublic, "/"), serveStatus).kind, "run", "… remove allowed");

        terminal(funnelOn(config({ "/": ours, "/sock": { Proxy: "unix:/run/app.sock" } }), "/"), "a unix socket on the port");
        assertEqual(config({ "/sock": { Proxy: "unix:/run/app.sock" } }).entries[0].what, "unix", "a unix socket is read as one");
        terminal(funnelOn(config({ "/": ours, "/remote": { Proxy: "http://10.0.0.5:80" } }), "/"), "a proxy the module would not send");
        terminal(funnelOn(config({ "/": ours, "/old": { Redirect: "https://example.com/" } }), "/"), "a redirect on the port");
        terminal(funnelOn(config({ "/": ours, "/odd": { Future: 1 } }), "/"), "an unknown handler on the port");
        terminal(funnelOn(config({ "/": ours, "/t": { Text: "hi", AcceptAppCaps: ["example.com/cap/x"] } }), "/"), "a text with app capabilities on the port");
        terminal(funnelOn(config({ "/": ours, "/caps": { Proxy: "http://127.0.0.1:4000", AcceptAppCaps: ["example.com/cap/x"] } }), "/"), "a proxy with app capabilities");
        terminal(funnelOn(config({ "/": ours, "bad": ours }), "/"), "a handler not listed (malformed mount) on the port");
        same(config({ "/": ours, "bad": ours }).unlisted, [443], "… its port is known");
        terminal(funnelOn(config({ "/": ours }, false, { "old.example-tailnet.ts.net:443": { Handlers: { "/x": ours } } }), "/"), "an entry under an old name on the port");
        assertEqual(funnelOn(config({ "/": ours, "/api": { Proxy: "http://127.0.0.1:8080" }, "/hello": { Text: "hello" } }), "/").kind, "run",
                    "only the module's own kinds on the port: Funnel on allowed");

        // Text resend: never cut short, never without its app capabilities (item 6)
        const long = config({ "/": { Text: "x".repeat(2500) } });
        assertEqual(long.entries[0].complete, false, "a long text is kept cut, and said so");
        terminal(funnelOn(long, "/"), "a text longer than what is kept: not sent again");
        terminal(funnelOn(config({ "/": { Text: "hi", AcceptAppCaps: ["example.com/cap/x"] } }), "/"), "a text with app capabilities: not sent again");

        // Another (old) name of this device: not changed here (item 7)
        const old = ServeRules.parseConfig({ TCP: { "443": { HTTPS: true } }, Web: { "old.example-tailnet.ts.net:443": { Handlers: { "/": ours } } } });
        terminal(ServeRules.funnelPlan(old, old.entries[0].key, true, serveStatus, prefs), "an old name: Funnel on refused");
        terminal(ServeRules.removePlan(old, old.entries[0].key, serveStatus), "an old name: remove refused");
        const both = config({ "/": ours }, false, { "old.example-tailnet.ts.net:443": { Handlers: { "/": ours } } });
        assert(new Set(both.entries.map(entry => entry.key)).size === 2, "the same mount under two names: two keys");

        // Funnel off needs HTTPS serving (item 5)
        const funnel = ServeRules.parseConfig(fixture("serve-funnel.json"));
        const noHttps = Object.assign({}, serveStatus, { self: Object.assign({}, serveStatus.self, { caps: [] }) });
        same([ServeRules.funnelPlan(funnel, funnel.entries[0].key, false, noHttps, prefs).kind, ServeRules.funnelPlan(funnel, funnel.entries[0].key, false, noHttps, prefs).error],
             ["refused", "HTTPS certificates are off for this tailnet"], "Funnel off without the https capability: refused");

        // The page's questions and hint (item 2, item 8)
        const proxy = ServeRules.parseConfig(fixture("serve-proxy.json"));
        assertEqual(ServeRules.funnelQuestion(proxy, proxy.entries[0]), "Public, with 1 more?", "Funnel on names the other shares on the port");
        assertEqual(ServeRules.funnelQuestion(funnel, funnel.entries[1]), "Public?", "… alone on its port");
        same([ServeRules.addIsPublic(funnel, 443, false, serveStatus), ServeRules.addIsPublic(funnel, 8443, false, serveStatus), ServeRules.addIsPublic(funnel, 8443, true, serveStatus)],
             [true, false, true], "adding is public on a public port, or with the box checked");
        assertEqual(ServeRules.resetQuestion(proxy), "Stop all?", "stop all: what is listed");
        assertEqual(ServeRules.resetQuestion(ServeRules.parseConfig(fixture("serve-path.json"))), "Stop all, files too?", "stop all: files said");
        assertEqual(ServeRules.resetQuestion(ServeRules.parseConfig(fixture("serve-rich.json"))), "Stop all, terminal shares and services too?", "stop all: unlisted ones said");

        // A failed read is not "nothing shared" (item 4)
        same(ServeRules.planIntent({ action: "add", kind: "proxy", port: 443, localPort: 3000 }, { ok: false, error: "x", entries: [] }, serveStatus, prefs, "", "").error,
             "What is shared could not be read", "a failed read: nothing planned");
        assertEqual(ServeRules.planIntent({ action: "reset" }, { ok: false, error: "x", entries: [] }, serveStatus, prefs, "", "").kind, "run", "… but stop all still works");
    }

    // Terminal sessions (Foreground) and Tailscale Services: their ports are seen. A terminal's
    // port sits on this device's name, and tailscaled looks it up before the background config:
    // never made public, never used for a new share. A service's port is on the service's own
    // address: a plain share there is fine, Funnel is not offered
    function otherConfigs() {
        const terminal = (plan, message) => same([plan.kind, plan.error], ["refused", "Change this one in a terminal"], message);
        const inUse = (plan, port, message) => same([plan.kind, plan.error], ["refused", "Port " + port + " is in use"], message);
        const fg = ServeRules.parseConfig(fixture("serve-foreground.json"));
        same([fg.foreground, fg.foregroundPorts, fg.unlisted, fg.entries.length], [1, [8443], [8443], 1], "a terminal session: its port seen, not listed");
        assertEqual(ServeRules.publicProblem(fg, 8443, serveStatus), "Change this one in a terminal", "a terminal's port is never made public");
        inUse(ServeRules.addPlan(fg, { kind: "proxy", port: 8443, localPort: 5000, path: "/app", funnel: true }, serveStatus, prefs), 8443, "… nor shared on with Funnel");
        inUse(ServeRules.addPlan(fg, { kind: "proxy", port: 8443, localPort: 5000, path: "/app" }, serveStatus, prefs), 8443, "… nor shared on at all");
        inUse(ServeRules.addPlan(fg, { kind: "tcp", port: 8443, localPort: 22 }, serveStatus, prefs), 8443, "… nor forwarded");
        assertEqual(ServeRules.funnelPlan(fg, fg.entries[0].key, true, serveStatus, prefs).kind, "run", "the module's own port beside it: Funnel allowed");
        // Written behind the CLI's back (raw LocalAPI): a terminal session on the module's port
        const shared = ServeRules.parseConfig({
            TCP: { "443": { HTTPS: true } }, Web: { "self.example-tailnet.ts.net:443": { Handlers: { "/": { Proxy: "http://127.0.0.1:3000" } } } },
            Foreground: { "0000000000000003": { TCP: { "443": { HTTPS: true } }, Web: { "self.example-tailnet.ts.net:443": { Handlers: { "/docs": { Path: "/home/user1/docs" } } } } } }
        });
        terminal(ServeRules.funnelPlan(shared, shared.entries[0].key, true, serveStatus, prefs), "a terminal session on the same port: Funnel on refused");
        same(ServeRules.parseConfig({ Foreground: { a: { TCP: { "x": 1, "70000": {} }, Web: { "nohost": {} } }, b: 7 } }).foregroundPorts, [], "garbage in a session: no port");
        same(ServeRules.parseConfig({ Foreground: { a: { Web: { "self.example-tailnet.ts.net:9000": { Handlers: { "bad": 1 } } } } } }).foregroundPorts, [9000],
             "a malformed handler still holds its port");

        const rich = ServeRules.parseConfig(fixture("serve-rich.json"));
        same([rich.foregroundPorts, rich.servicePorts], [[10000], [443, 5432]], "the rich fixture: a terminal on 10000, a service on 443 and 5432");
        const service = ServeRules.parseConfig({
            TCP: { "443": { HTTPS: true } }, Web: { "self.example-tailnet.ts.net:443": { Handlers: { "/": { Proxy: "http://127.0.0.1:3000" } } } },
            Services: { "svc:example": { Web: { "example.example-tailnet.ts.net:443": { Handlers: { "/": { Proxy: "http://127.0.0.1:9000" } } } } } }
        });
        terminal(ServeRules.funnelPlan(service, service.entries[0].key, true, serveStatus, prefs), "a service on the port: Funnel on refused");
        assertEqual(ServeRules.addPlan(service, { kind: "proxy", port: 443, localPort: 5000, path: "/app" }, serveStatus, prefs).kind, "run",
                    "… a plain share beside it allowed");
    }

    // After Funnel went on, the config read again: a port that now holds more than the plan
    // allowed has Funnel turned off at once (the module's own entry sent again with serve)
    function afterPublic() {
        const self = "self.example-tailnet.ts.net:443";
        const config = (handlers, funnelOn) => ServeRules.parseConfig({
            TCP: { "443": { HTTPS: true } }, Web: { [self]: { Handlers: handlers } }, AllowFunnel: funnelOn ? { [self]: true } : {}
        });
        const ours = { Proxy: "http://127.0.0.1:3000" };
        const empty = ServeRules.parseConfig("{}");
        // Which plans make a port public
        const funnel = ServeRules.parseConfig(fixture("serve-funnel.json"));
        assertEqual(ServeRules.funnelPlan(funnel, funnel.entries[1].key, true, serveStatus, prefs).publicPort, 8443, "Funnel on: its port checked after");
        assertEqual(ServeRules.funnelPlan(funnel, funnel.entries[0].key, false, serveStatus, prefs).publicPort, 0, "Funnel off: nothing to check");
        assertEqual(ServeRules.addPlan(empty, { kind: "proxy", port: 8443, localPort: 8080, funnel: true }, serveStatus, prefs).publicPort, 8443, "adding with Funnel: checked");
        assertEqual(ServeRules.addPlan(funnel, { kind: "proxy", port: 443, localPort: 5000, path: "/new" }, serveStatus, prefs).publicPort, 443, "adding to a public port: checked");
        assertEqual(ServeRules.addPlan(empty, { kind: "proxy", port: 443, localPort: 3000 }, serveStatus, prefs).publicPort, 0, "a private share: nothing to check");

        const check = parsed => ServeRules.publicCheck(parsed, 443, serveStatus, prefs);
        assertEqual(check(config({ "/": ours }, true)).kind, "nothing", "only what was planned: left public");
        assertEqual(check(config({ "/": ours, "/files": { Path: "/srv/share" } }, false)).kind, "nothing", "not public (any more): nothing");
        same(check(config({ "/": ours, "/files": { Path: "/srv/share" } }, true)).argv, ["tailscale", "serve", "--bg", "--yes", "--https=443", "http://127.0.0.1:3000"],
             "a path appeared on the public port: Funnel off at once");
        assertEqual(check(config({ "/": ours, "/files": { Path: "/srv/share" } }, true)).what, "Turn off Funnel", "… its words for the prompt");
        same(check(config({ "/app": ours, "/x": { Redirect: "https://example.com/" } }, true)).argv,
             ["tailscale", "serve", "--bg", "--yes", "--https=443", "--set-path=/app", "http://127.0.0.1:3000"], "… with the entry's own path");
        const terminalNow = ServeRules.parseConfig({ TCP: { "443": { HTTPS: true } }, Web: { [self]: { Handlers: { "/": ours } } }, AllowFunnel: { [self]: true },
                                                     Foreground: { "0000000000000004": { TCP: { "443": { HTTPS: true } } } } });
        assertEqual(check(terminalNow).kind, "run", "a terminal session appeared on the port: Funnel off");
        same([check(config({ "/files": { Path: "/srv/share" } }, true)).kind, check(config({ "/files": { Path: "/srv/share" } }, true)).error],
             ["refused", "Port 443 is public. Turn Funnel off in a terminal."], "nothing the module could send again: said");
        assertEqual(check({ ok: false, error: "x", entries: [] }).error, "Couldn't check port 443. Funnel may still be on.", "the read failed: not checked, said so");
        const noHttps = Object.assign({}, serveStatus, { self: Object.assign({}, serveStatus.self, { caps: [] }) });
        assertEqual(ServeRules.publicCheck(config({ "/": ours, "/files": { Path: "/srv/share" } }, true), 443, noHttps, prefs).kind, "refused",
                    "serve with HTTPS not possible now: said, not sent");

        // A terminal session's own AllowFunnel counts too (tailscaled honours it)
        const fgFunnel = ServeRules.parseConfig({ TCP: { "443": { HTTPS: true } }, Web: { [self]: { Handlers: { "/": ours } } },
                                                  Foreground: { "0000000000000005": { AllowFunnel: { [self]: true, "self.example-tailnet.ts.net:8443": false } } } });
        same([fgFunnel.funnelOn, fgFunnel.funnelHosts, fgFunnel.entries[0].funnel], [true, [{ host: "self.example-tailnet.ts.net", port: 443 }], true],
             "a session's Funnel: on, its host:port known, the entry marked public");
        assert(ServeRules.portPublic(fgFunnel, 443, serveStatus), "… the port public");
        assert(!ServeRules.portPublic(fgFunnel, 8443, serveStatus), "… a false one is not");
        same(ServeRules.parseConfig({ Foreground: { a: { AllowFunnel: 1 }, b: null } }).funnelHosts, [], "a malformed session: no Funnel");
        // The notices name the port
        same(["off", "failed", "password", "unchecked", "public"].map(kind => ServeRules.funnelNotice(kind, 8443)),
             ["Funnel off. Something else is on port 8443.", "Couldn't turn Funnel off on port 8443.",
              "Port 8443 is public with something else on it. Turn Funnel off on Tailscale's page.",
              "Couldn't check port 8443. Funnel may still be on.", "Port 8443 is public. Turn Funnel off in a terminal."], "the notices");
        // How turning Funnel off after the check ended: told, offered on the page, or silent
        const ended = extra => Object.assign({ ok: false, dismissed: false, elevated: false, code: 1, message: "", error: "" }, extra);
        const denied = "Access denied: serve config denied";
        same(ServeRules.funnelOffOutcome(ended({ ok: true, code: 0 }), true), { notice: "off", offer: false }, "funnel off: done — told, nothing offered");
        same(ServeRules.funnelOffOutcome(ended({ dismissed: true, elevated: true }), true), { notice: "", offer: true },
             "funnel off: the click's prompt dismissed — nothing told, the button stays");
        same(ServeRules.funnelOffOutcome(ended({ error: denied }), false), { notice: "password", offer: true },
             "funnel off: no click (the check waited), refused for want of a password — the user told to click, the button offered");
        same(ServeRules.funnelOffOutcome(ended({ error: denied, elevated: true }), true), { notice: "failed", offer: true },
             "funnel off: refused as administrator at the click — failed, offered again");
        same(ServeRules.funnelOffOutcome(ended({ error: "something broke" }), false), { notice: "failed", offer: true }, "funnel off: another failure — failed, offered");
        same(ServeRules.funnelOffOutcome(null, false), { notice: "failed", offer: true }, "funnel off: no outcome — failed, never \"off\"");
    }

    function certificates() {
        assertEqual(CertRules.domainFor(serveStatus), "self.example-tailnet.ts.net", "this computer's own name from CertDomains");
        same(CertRules.domains({ certDomains: ["-x.ts.net", "a/b.ts.net", "ok.example-tailnet.ts.net", "nodot"] }), ["ok.example-tailnet.ts.net"], "unsafe names dropped");
        assertEqual(CertRules.domainFor({ certDomains: ["other.example-tailnet.ts.net"], self: { dnsName: "self.example-tailnet.ts.net" } }), "", "only its own name");
        assertEqual(CertRules.problem(plainStatus, true, "/d"), "HTTPS certificates are off for this tailnet", "no CertDomains");
        assertEqual(CertRules.problem(serveStatus, false, "/d"), "Needs the operator", "not the operator");
        assertEqual(CertRules.problem(serveStatus, true, "/d"), "", "the operator: offered");
        assertEqual(CertRules.certDir("/home/user1/.local/share/h2s-shell/module-data/tailscale"), "/home/user1/.local/share/h2s-shell/module-data/tailscale/certs",
                    "the folder: in the module's data directory (module.dataDirectory)");
        assertEqual(CertRules.certDir(""), "", "no data directory (the shell could not make it): none");
        assertEqual(CertRules.certDir("relative"), "", "… nor a relative one");
        const argv = CertRules.argv("/d", "self.example-tailnet.ts.net", "/bin/timeout", 180, "/bin/tailscale", "/usr/bin/openssl");
        same(argv.slice(3), ["sh", "/d", "self.example-tailnet.ts.net", "/bin/timeout", "180", "/bin/tailscale", "/usr/bin/openssl"],
             "the script's arguments: timeout and openssl by the paths found, the limit");
        assertEqual(CertRules.argv("/d", "self.example-tailnet.ts.net", "/bin/timeout", 180, "/bin/tailscale", "openssl")[9], "", "openssl not by absolute path: none");
        assertEqual(CertRules.argv("/d", "self.example-tailnet.ts.net", "timeout", 180, "/bin/tailscale", "")[6], "", "timeout not by absolute path: none");
        same(CertRules.argv("/d", "self.example-tailnet.ts.net", "/bin/timeout", 0, "/bin/tailscale", ""), [], "no limit of its own: nothing");
        assert(/"\$limit" -k 5 "\$seconds" "\$tailscale" cert /.test(CertRules.script),
               "tailscale cert under the script's own timeout: it ends even where the runner signals only sh");
        assert(CertRules.script.indexOf("command -v") < 0 && CertRules.checkScript.indexOf("command -v") < 0, "openssl never looked up by name in the scripts");
        same(CertRules.checkArgv({ cert: "/d/a.crt", key: "/d/a.key" }, "/usr/bin/openssl").slice(3), ["sh", "/d/a.crt", "/d/a.key", "/usr/bin/openssl"], "the check's arguments");
        same(CertRules.checkArgv({ cert: "/d/a.crt", key: "/d/a.key" }, "").slice(4), ["/d/a.crt", "/d/a.key", ""], "… no openssl: \"\"");
        same(CertRules.checkArgv(null, "/usr/bin/openssl"), [], "… no files: nothing");
        same(CertRules.argv("/d", "self.example-tailnet.ts.net", "/bin/timeout", 180, "tailscale", ""), [], "tailscale not by absolute path: nothing");
        assertEqual(CertRules.expiry("notAfter=Feb 14 12:00:00 2027 GMT\n"), Date.UTC(2027, 1, 14, 12, 0, 0), "openssl's end date");
        assertEqual(CertRules.expiry("garbage"), 0, "no date");
    }

    function lock() {
        const off = LockRules.parse(fixture("lock-disabled.json"));
        same([off.ok, off.enabled, off.lockedOut, LockRules.summary(off)], [true, false, false, "Off"], "lock off");
        assert(off.publicKey.startsWith("tlpub:") && off.nodeKey.startsWith("nodekey:"), "keys read");
        const signed = LockRules.parse(fixture("lock-signed.json"));
        same([signed.enabled, signed.signed, signed.trustedKeys, signed.lockedOut, LockRules.attention(signed)], [true, true, 2, false, null], "signed");
        const out = LockRules.parse(fixture("lock-locked-out.json"));
        same([out.lockedOut, out.trustedKeys, out.filteredPeers, LockRules.summary(out)], [true, 3, 1, "Locked out"], "locked out");
        assertEqual(LockRules.attention(out).kind, "locked-out", "locked out: attention");
        same(LockRules.parse("Tailnet lock is NOT enabled.").ok, false, "the text form: not ok");
        same(LockRules.parse({ Enabled: true, NodeKeySigned: false, PublicKey: "tlpub:-x", NodeKey: "nodekey:00" }).lockedOut, false, "a malformed key: not called locked out");
        same([0, 1, 2, 3, 10].map(failures => LockRules.retryMs(failures, 2000, 60000)), [2000, 4000, 8000, 16000, 60000],
             "a failed read retried after 2 s, doubling, at most a minute");
        same([LockRules.retryMs(-1, 2000, 60000), LockRules.retryMs(NaN, 2000, 60000), LockRules.retryMs(1e9, 2000, 60000)], [2000, 2000, 60000],
             "… a count that is not one: the first wait; a huge one: the longest");
        same([LockRules.retryMs(0, 0, 0), LockRules.retryMs(3, 500, 100)], [2000, 500], "… limits that are not ones: 2 s, never past the first");
        same([LockRules.keepsStatus("running|nodekey:1", "running|nodekey:1"), LockRules.keepsStatus("running|nodekey:1", "")], [true, true],
             "a status read under this key: kept while it stays, and for the page while not connected");
        same([LockRules.keepsStatus("running|nodekey:1", "running|nodekey:2"), LockRules.keepsStatus("", "running|nodekey:1"), LockRules.keepsStatus(null, "running|nodekey:1")],
             [false, false, false], "another key (an account switch), or read while not connected: unknown once connected");
    }

    function networkExit() {
        const exitStatus = TailscaleRules.parseStatus(fixture("status-rich.json"));
        const nodes = TailscaleRules.exitNodes(exitStatus, prefs, "");
        const online = nodes.own.concat(...nodes.countries.map(country => [].concat(...country.cities.map(city => city.nodes)))).find(option => option.online);
        const table = { "cafe-uuid": { choice: online.id, label: online.name }, "home-uuid": { choice: "none" }, "bad id!": { choice: "none" } };
        const networks = [{ id: "cafe-uuid", name: "Café", kind: "wifi", active: true }, { id: "home-uuid", name: "Home", kind: "ethernet", active: false }];
        same(NetworkExitRules.rows(table).map(row => row.id), ["cafe-uuid", "home-uuid"], "bad ids dropped");
        const decide = extra => NetworkExitRules.decide(Object.assign({ table: table, networks: networks, lastKey: "", prefs: prefs, backendState: "Running", peersRead: true, exitNodes: nodes, canChange: true, useProblem: "" }, extra));
        same([decide({}).kind, decide({}).name, decide({}).args.node], ["run", "exitNode", online.argument], "café up: its exit node");
        assertEqual(decide({ prefs: null }).kind, "wait", "prefs not read: wait");
        assertEqual(decide({ lastKey: "cafe-uuid" }).kind, "same", "the same networks again: left alone (a manual choice stays)");
        assertEqual(decide({ canChange: false }).kind, "needs-operator", "not the operator: nothing run");
        assertEqual(decide({ useProblem: "offering" }).kind, "refused", "offering an exit node: refused");
        assertEqual(decide({ networks: [networks[0], Object.assign({}, networks[1], { active: true })] }).kind, "conflict", "two networks disagree");
        const home = decide({ networks: [Object.assign({}, networks[0], { active: false }), Object.assign({}, networks[1], { active: true })] });
        same([home.kind, home.key], ["already", "home-uuid"], "home up, no exit node in use: already");
        const homeUsing = decide({ networks: [networks[1]].map(network => Object.assign({}, network, { active: true })), prefs: Object.assign({}, prefs, { exitNodeId: "nX" }) });
        same([homeUsing.kind, homeUsing.name], ["run", "exitNodeNone"], "home up with an exit node in use: cleared");
        assertEqual(decide({ networks: [], lastKey: "cafe-uuid" }).kind, "none-marked", "no marked network up");
        assertEqual(decide({ table: { "cafe-uuid": { choice: "nGONE" } } }).kind, "unavailable", "a node that is gone");
        // Tailscale not up yet (boot, resume, off): wait, the key not taken, so it is applied later
        same([decide({ backendState: "Stopped" }).kind, decide({ backendState: "Stopped" }).key], ["wait", ""], "Tailscale off: wait (never brought up)");
        assertEqual(decide({ backendState: "Starting" }).kind, "wait", "Tailscale starting: wait");
        assertEqual(decide({ backendState: undefined }).kind, "wait", "status not read: wait");
        same([decide({ table: { "cafe-uuid": { choice: "nGONE" } }, peersRead: false }).kind, decide({ table: { "cafe-uuid": { choice: "nGONE" } }, peersRead: false }).key],
             ["wait", ""], "no peer list yet: the node is not known to be gone — wait");
        assertEqual(decide({ peersRead: false }).kind, "run", "a node already known: applied without waiting for more");
        assertEqual(decide({ table: { "cafe-uuid": { choice: "auto" } } }).name, "exitNodeAuto", "automatic");
        same(Object.keys(NetworkExitRules.withRow(table, "home-uuid", null)), ["cafe-uuid"], "removed");

        // What is wanted, and the wanted node's state (one coming back must be noticed)
        assertEqual(decide({}).choice, online.id, "the decision names what is wanted");
        assertEqual(NetworkExitRules.wanted(table, [networks[0], Object.assign({}, networks[1], { active: true })]), ["none", online.id].sort().join(","), "two networks: both wants");
        assertEqual(NetworkExitRules.wantedNodes(table, networks, nodes), online.id + ":up", "the wanted node online");
        assertEqual(NetworkExitRules.wantedNodes({ "cafe-uuid": { choice: "nGONE" } }, networks, nodes), "nGONE:gone", "… gone");
        assertEqual(NetworkExitRules.wantedNodes({ "cafe-uuid": { choice: "auto" } }, networks, nodes), "", "automatic: no node to watch");

        // Only an applied choice (or nothing to do) takes the networks; the rest are held open,
        // tried again when what stopped them changes, and notified once per change
        const react = (result, held, noticed) => NetworkExitRules.react(result, held ?? null, noticed ?? "");
        const gone = decide({ table: { "cafe-uuid": { choice: "nGONE" } } });
        const unavailable = react(gone);
        same([unavailable.act, unavailable.notify, unavailable.held], ["hold", true, { key: "cafe-uuid", choice: "nGONE", kind: "unavailable", seen: "|" }], "unavailable: held open, notified");
        same([react(gone, unavailable.held, NetworkExitRules.noticeKey(gone)).act, react(gone, unavailable.held, NetworkExitRules.noticeKey(gone)).notify], ["none", false],
             "… the same again: nothing new, no second notice");
        const back = decide({ table: { "cafe-uuid": { choice: online.id } } });
        assertEqual(react(back, { key: "cafe-uuid", choice: online.id, kind: "unavailable" }).act, "run", "the node back: tried again");
        assertEqual(react(decide({ canChange: false })).act, "hold", "needs the operator: held");
        assertEqual(react(decide({}), { key: "cafe-uuid", choice: online.id, kind: "needs-operator" }, "cafe-uuid|" + online.id).act, "run", "… made the operator: tried again");
        assertEqual(react(decide({ useProblem: "offering" })).act, "hold", "refused: held");
        assertEqual(react(decide({ networks: [networks[0], Object.assign({}, networks[1], { active: true })] })).act, "hold", "conflict: held");
        assertEqual(react(decide({}), { key: "cafe-uuid", choice: online.id, kind: "failed" }).act, "none", "a failed run: not tried again in a loop");
        assertEqual(react(decide({ table: { "cafe-uuid": { choice: "auto" } } }), { key: "cafe-uuid", choice: online.id, kind: "failed" }).act, "run", "… another choice: tried");
        same([react(home).act, react(decide({ networks: [], lastKey: "cafe-uuid" })).act], ["take", "take"], "already, none marked: taken");
        same([react(decide({ lastKey: "cafe-uuid" })).act, react(decide({ prefs: null })).act], ["none", "none"], "same, wait: nothing");
        assertEqual(react(gone, null, NetworkExitRules.noticeKey(gone)).notify, false, "a change already notified: not again");
        same(react(decide({ networks: [], lastKey: "" }), { key: "cafe-uuid", choice: online.id, kind: "failed" }), { act: "release", held: null, notify: false },
             "back on the networks last done with: the hold dropped");
        assertEqual(react(decide({ networks: [], lastKey: "" })).act, "none", "… nothing held: nothing");

        // A choice made by hand while held stays: the exit node in prefs other than when the
        // hold began → the networks taken, never switched back by the module
        const heldGone = react(gone).held;
        assertEqual(heldGone.seen, "|", "the hold keeps the exit node seen when it began");
        const manual = react(decide({ prefs: Object.assign({}, prefs, { exitNodeId: "nManual" }) }), Object.assign({}, heldGone, { choice: online.id }));
        same([manual.act, manual.manual], ["take", true], "the node back after a manual pick: taken, not switched");
        const operatorManual = react(decide({ prefs: Object.assign({}, prefs, { exitNodeId: "nManual" }) }),
                                     { key: "cafe-uuid", choice: online.id, kind: "needs-operator", seen: "|" });
        assertEqual(operatorManual.act, "take", "made the operator after a manual pick: taken");
        assertEqual(react(decide({}), { key: "cafe-uuid", choice: online.id, kind: "needs-operator", seen: "|" }).act, "run", "nothing picked by hand: applied");
        assertEqual(react(decide({ networks: [], lastKey: "" }), { key: "cafe-uuid", choice: online.id, kind: "failed", seen: "nOther|" }).act, "release",
                    "another set of networks: the hand check does not apply");
        // After a restart: the hold from the store
        same(NetworkExitRules.restoredHold({ key: "cafe-uuid", choice: online.id, kind: "failed", seen: "|" }), { key: "cafe-uuid", choice: online.id, kind: "restart", seen: "|" },
             "a failed run is tried once more after a restart");
        same([NetworkExitRules.restoredHold(null), NetworkExitRules.restoredHold({ key: 1 }), NetworkExitRules.restoredHold({ key: "", choice: "", kind: "x", seen: "" })],
             [null, null, null], "not a hold: none");
        assertEqual(react(decide({}), NetworkExitRules.restoredHold({ key: "cafe-uuid", choice: online.id, kind: "failed", seen: "|" })).act, "run", "… so it runs");
        assertEqual(react(decide({ prefs: Object.assign({}, prefs, { exitNodeId: "nManual" }) }),
                          NetworkExitRules.restoredHold({ key: "cafe-uuid", choice: online.id, kind: "unavailable", seen: "|" })).act, "take",
                    "… and a pick by hand before the restart still stays");
        same(Object.keys(NetworkExitRules.withRow({}, "__proto__", "none")), [], "a prototype name is not a network");

        // "for now" ended (clearUnmarked) with no marked network up: no exit node — never "same"
        // or "none-marked"; with a network's choice up, that choice as always
        const using = Object.assign({}, prefs, { exitNodeId: "nX" });
        const cleared = decide({ networks: [], lastKey: "", clearUnmarked: true, prefs: using });
        same([cleared.kind, cleared.name, cleared.key, cleared.choice], ["run", "exitNodeNone", "", "none"], "\"for now\" ended, no marked network up: the exit node turned off");
        same([decide({ networks: [], lastKey: "", clearUnmarked: true }).kind, decide({ networks: [], lastKey: "", clearUnmarked: true, prefs: using, canChange: false }).kind,
              decide({ networks: [], lastKey: "", clearUnmarked: true, prefs: using, useProblem: "offering" }).kind],
             ["already", "needs-operator", "run"], "… none in use: already; not the operator: needs it (never a prompt); offering one: turning off is never refused");
        same([decide({ lastKey: "", clearUnmarked: true }).name, decide({ networks: [], lastKey: "" , prefs: using }).kind], ["exitNode", "same"],
             "… a marked network up: its choice; without clearUnmarked nothing changes (\"same\")");
        assertEqual(react(cleared).act, "run", "… run");
        assertEqual(react(decide({ networks: [], lastKey: "", clearUnmarked: true })).act, "take", "… already: taken");

        // What decides the exit node now: a choice made by hand "for now", the network's, or
        // neither (for the chooser's header and its "Default"). The network's is said only
        // while the exit node in use is still what it chose
        const inUse = Object.assign({}, prefs, { exitNodeId: online.id });
        const effect = extra => NetworkExitRules.effect(Object.assign({ table: table, networks: networks, overridden: false, lastKey: "cafe-uuid",
                                                                         decisionKind: "applied", held: false, prefs: inUse }, extra));
        same(effect({}), { kind: "network", from: "network", network: "Café", label: online.name }, "café up, its choice applied and in use: in effect, for Café");
        same([NetworkExitRules.effectText(effect({})), NetworkExitRules.defaultDetail(effect({}))], ["for Café", ""], "… \"for Café\", no \"Default\"");
        same([effect({ prefs: Object.assign({}, prefs, { exitNodeId: "nOther" }) }).kind, effect({ prefs: prefs }).kind, effect({ prefs: null }).kind,
              effect({ prefs: Object.assign({}, inUse, { ok: false }) }).kind], ["", "", "", ""],
             "the exit node changed outside the shell (another node, none), or not read: not called the café's");
        const homeUp = [Object.assign({}, networks[0], { active: false }), Object.assign({}, networks[1], { active: true })];
        same([effect({ networks: homeUp, lastKey: "home-uuid", prefs: prefs }).kind, effect({ networks: homeUp, lastKey: "home-uuid", prefs: Object.assign({}, prefs, { exitNodeIp: "100.64.0.9" }) }).kind],
             ["network", ""], "home's \"no exit node\": in effect while none is used, not once one is set outside the shell");
        const autoTable = { "cafe-uuid": { choice: "auto" } };
        same([effect({ table: autoTable }).kind, effect({ table: autoTable, prefs: prefs }).kind], ["network", ""], "automatic: in effect while an exit node is used");
        same(effect({ overridden: true }), { kind: "override", from: "network", network: "Café", label: online.name }, "chosen by hand: it overrides the café's choice");
        same([NetworkExitRules.effectText(effect({ overridden: true })), NetworkExitRules.defaultDetail(effect({ overridden: true }))],
             ["for now", "Café: " + online.name], "… \"for now\"; \"Default\" names what it brings back");
        same(effect({ overridden: true, networks: [] }), { kind: "override", from: "none", network: "", label: "No exit node" },
             "chosen by hand with no marked network up: \"for now\" too, \"Default\" brings back no exit node");
        same([NetworkExitRules.effectText(effect({ overridden: true, networks: [] })), NetworkExitRules.defaultDetail(effect({ overridden: true, networks: [] })), effect({ networks: [] }).kind],
             ["for now", "No exit node", ""], "… its words; without a choice by hand nothing is in effect");
        same([effect({ lastKey: "" }).kind, effect({ held: true }).kind, effect({ decisionKind: "unavailable" }).kind, effect({ decisionKind: "manual" }).kind],
             ["", "", "", ""], "the café's choice not applied (not taken, held, unavailable, a pick outside the shell): not said to be in effect");
        const both = networks.map(network => Object.assign({}, network, { active: true }));
        same([effect({ networks: both, lastKey: "cafe-uuid home-uuid" }).kind, effect({ networks: both, overridden: true }).kind, NetworkExitRules.defaultDetail(effect({ networks: both, overridden: true }))],
             ["", "override", ""], "two networks up that want different nodes: neither in effect; chosen by hand, \"Default\" without a detail");
        assertEqual(effect({ networks: [{ id: "cafe-uuid", name: "  Long\nname " + "x".repeat(60), kind: "wifi", active: true }] }).network.length, 40,
                    "a network's name on one line, cut");
        assertEqual(NetworkExitRules.effectText({ kind: "network", network: "", label: "" }), "for this network", "… a network without a name");
    }
}
