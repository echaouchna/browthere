import Foundation
import Testing
@testable import BrowThere

private func ctx(_ s: String, from app: String? = nil) -> LinkContext {
    LinkContext(url: URL(string: s)!, sourceApp: app)
}

private func rule(_ conditions: [Condition], all: Bool = true) -> Rule {
    Rule(matchAll: all, conditions: conditions, target: Target(bundleID: "com.google.Chrome"))
}

@Test func domainMatchesSubdomains() {
    let r = rule([Condition(field: .host, op: .isDomain, value: "*.GitHub.com")])
    #expect(RuleEngine.matches(r, ctx("https://github.com/a")))
    #expect(RuleEngine.matches(r, ctx("https://gist.github.com/a")))
    #expect(!RuleEngine.matches(r, ctx("https://notgithub.com/a")))
}

@Test func wildcardAndRegex() {
    let w = rule([Condition(field: .url, op: .wildcard, value: "https://*.zoom.us/j/*")])
    #expect(RuleEngine.matches(w, ctx("https://acme.zoom.us/j/123")))
    #expect(!RuleEngine.matches(w, ctx("https://acme.zoom.us/profile")))
    let re = rule([Condition(field: .path, op: .regex, value: "^/meet/\\d+$")])
    #expect(RuleEngine.matches(re, ctx("https://x.com/meet/42")))
    let bad = rule([Condition(field: .path, op: .regex, value: "([")])
    #expect(!RuleEngine.matches(bad, ctx("https://x.com/([")))
}

@Test func sourceAppAndAnyAll() {
    let conds = [Condition(field: .sourceApp, op: .equals, value: "com.tinyspeck.slackmacgap"),
                 Condition(field: .host, op: .isDomain, value: "atlassian.net")]
    #expect(!RuleEngine.matches(rule(conds), ctx("https://a.atlassian.net", from: "com.apple.mail")))
    #expect(RuleEngine.matches(rule(conds), ctx("https://a.atlassian.net", from: "com.tinyspeck.slackmacgap")))
    #expect(RuleEngine.matches(rule(conds, all: false), ctx("https://a.atlassian.net", from: "com.apple.mail")))
}

@Test func firstEnabledRuleWins() {
    var a = rule([Condition(field: .host, op: .isDomain, value: "example.com")]); a.name = "a"; a.enabled = false
    var b = rule([Condition(field: .host, op: .isDomain, value: "example.com")]); b.name = "b"
    var c = rule([Condition(field: .url, op: .contains, value: "example")]); c.name = "c"
    #expect(RuleEngine(rules: [a, b, c]).firstMatch(ctx("https://example.com"))?.name == "b")
    #expect(RuleEngine(rules: [rule([Condition(field: .host, op: .isDomain, value: "")])]).firstMatch(ctx("https://x.com")) == nil)
}

@Test func cleanerUnwrapsAndStrips() {
    let safe = URL(string: "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fgithub.com%2Fx%3Futm_source%3Dmail%26id%3D1&data=abc")!
    #expect(URLCleaner.clean(safe, unwrap: true, strip: true).absoluteString == "https://github.com/x?id=1")
    let g = URL(string: "https://www.google.com/url?q=https://example.com/&sa=D")!
    #expect(URLCleaner.clean(g, unwrap: true, strip: false).absoluteString == "https://example.com/")
    let plain = URL(string: "https://example.com/?a=1&fbclid=zz")!
    #expect(URLCleaner.clean(plain, unwrap: false, strip: true).absoluteString == "https://example.com/?a=1")
    #expect(URLCleaner.clean(plain, unwrap: false, strip: false) == plain)
}

@Test func argumentTemplates() {
    #expect(Launcher.splitArguments("--profile-directory=\"Profile 2\" {url}", url: "U") == ["--profile-directory=Profile 2", "U"])
    #expect(Launcher.splitArguments("-P work", url: "U") == ["-P", "work", "U"])
}

@Test func parsesFirefoxProfilesIni() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try """
    [Install1]
    Default=Profiles/a
    [Profile1]
    Name=work
    Path=Profiles/b
    [Profile0]
    Name=default
    Path=Profiles/a
    [General]
    Version=2
    """.write(to: dir.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)
    #expect(Discovery.firefoxProfiles(dir).map(\.name) == ["work", "default"])
}

@Test func parsesChromiumLocalState() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try """
    {"profile":{"profiles_order":["Profile 1","Default"],"info_cache":{
      "Default":{"name":"Personal","user_name":"me@x.com","profile_highlight_color":-16777216},
      "Profile 1":{"name":"Work","user_name":""}}}}
    """.write(to: dir.appendingPathComponent("Local State"), atomically: true, encoding: .utf8)
    let ps = Discovery.chromiumProfiles(dir)
    #expect(ps.map(\.id) == ["Profile 1", "Default"])
    #expect(ps[1].detail == "me@x.com" && ps[0].detail == nil)
    #expect(ps[1].launch == .chromium(folder: "Default"))
}

@Test func siteWithPathMatchesBySegment() {
    for (field, op) in [(ConditionField.host, ConditionOp.isDomain), (.url, .isUnder)] {
        let r = rule([Condition(field: field, op: op, value: "https://gitlab.com/my-group/")])
        #expect(RuleEngine.matches(r, ctx("https://gitlab.com/my-group")))
        #expect(RuleEngine.matches(r, ctx("https://gitlab.com/My-Group/team/repo/-/merge_requests/1?x=1")))
        #expect(RuleEngine.matches(r, ctx("https://www.gitlab.com/my-group/x")))
        #expect(!RuleEngine.matches(r, ctx("https://gitlab.com/my-group-old/x")))
        #expect(!RuleEngine.matches(r, ctx("https://gitlab.com/other-group")))
        #expect(!RuleEngine.matches(r, ctx("https://github.com/my-group")))
    }
    #expect(RuleEngine.parseSite("www.gitlab.com/a%20b/?q#f") == ("gitlab.com", "/a b"))
    let exact = rule([Condition(field: .host, op: .equals, value: "www.example.com")])
    #expect(RuleEngine.matches(exact, ctx("https://www.example.com/")))
}

@Test func unwrapsTeamsSafeLinks() {
    let teams = URL(string: "https://teams.public.onecdn.static.microsoft/evergreen-assets/safelinks/2/atp-safelinks.html?url=https%3A%2F%2Ftickets.example.com%2Fitem.do%3Fid%3D42%26rows%3D377&locale=en-us&dest=https%3A%2F%2Fteams.microsoft.com")!
    let out = URLCleaner.clean(teams, unwrap: true, strip: true)
    #expect(out.host == "tickets.example.com")
    #expect(out.absoluteString == "https://tickets.example.com/item.do?id=42&rows=377")
    let old = URL(string: "https://statics.teams.cdn.office.net/evergreen-assets/safelinks/1/atp-safelinks.html?url=https%3A%2F%2Fexample.com%2F")!
    #expect(URLCleaner.clean(old, unwrap: true, strip: false).absoluteString == "https://example.com/")
    // Ordinary pages that merely have a ?url= parameter are left alone.
    let normal = URL(string: "https://example.com/share?url=https%3A%2F%2Fother.com")!
    #expect(URLCleaner.clean(normal, unwrap: true, strip: false) == normal)
}

@Test func launchesReuseExistingWindows() {
    let url = URL(string: "https://example.com/a")!
    func pick(_ engine: Engine, _ launch: ProfileLaunch?, privately: Bool = false) -> PickTarget {
        let profile = launch.map { BrowserProfile(id: "p", name: "P", launch: $0) }
        return PickTarget(
            target: Target(bundleID: "x", profile: profile?.id, privateWindow: privately),
            browser: Browser(bundleID: "x", name: "X", appURL: URL(fileURLWithPath: "/x"), engine: engine, profiles: []),
            profile: profile)
    }
    let cases: [PickTarget] = [
        pick(.chromium, .chromium(folder: "Default")), pick(.chromium, .chromium(folder: "Profile 2"), privately: true),
        pick(.firefox, .firefox(name: "work")), pick(.firefox, .firefox(name: "work"), privately: true),
        pick(.chromium, nil, privately: true), pick(.firefox, nil, privately: true),
    ]
    for c in cases {
        let args = Launcher.arguments(for: url, in: c) ?? []
        #expect(!args.contains { $0.lowercased().contains("new-window") }, "\(args)")
        #expect(args.last == url.absoluteString)
    }
    #expect(Launcher.arguments(for: url, in: pick(.firefox, .firefox(name: "work")))?.contains("-new-tab") == true)
    // No profile, not private (Safari, or a browser as a whole): a plain open, which reuses the front window.
    #expect(Launcher.arguments(for: url, in: pick(.chromium, nil)) == nil)
    #expect(Launcher.arguments(for: url, in: pick(.safari, nil, privately: true)) == nil)
}

/// The debounced save runs off the main thread; it must not trip MainActor isolation checks.
@MainActor @Test func savesConfigInBackground() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("browthere-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ConfigStore(fileURL: file)
    store.config.stripTracking.toggle()
    try await Task.sleep(for: .seconds(0.7))
    let saved = try JSONDecoder().decode(AppConfig.self, from: Data(contentsOf: file))
    #expect(saved.stripTracking == store.config.stripTracking)

    // flushSave writes pending debounced changes synchronously (used on app termination).
    store.config.unwrapRedirects.toggle()
    store.flushSave()
    let flushed = try JSONDecoder().decode(AppConfig.self, from: Data(contentsOf: file))
    #expect(flushed.unwrapRedirects == store.config.unwrapRedirects)
}

@Test func parsesArcSpaces() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("arc-\(UUID().uuidString).json")
    try Data("""
    {"sidebar":{"containers":[{"global":{}},{"spaces":[
      "A1",{"id":"A1","title":"Work","profile":{"default":true}},
      "B2",{"id":"B2","title":null,"profile":{"custom":{"_0":{"directoryBasename":"Profile 1"}}}}
    ],"items":[]}]}}
    """.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let spaces = Discovery.arcSpaces(file)
    #expect(spaces.map(\.name) == ["Work", "Space 2"])
    #expect(spaces.map(\.id) == ["space:A1", "space:B2"])
    #expect(spaces[1].launch == .arcSpace(id: "B2", title: "", index: 2))
}

@Test func arcOpensSpacesByScript() {
    let url = URL(string: "https://example.com/a")!
    let arc = Browser(bundleID: Discovery.arcBundleID, name: "Arc", appURL: URL(fileURLWithPath: "/x"), engine: .chromium, profiles: [])
    let work = BrowserProfile(id: "space:A1", name: "Work", launch: .arcSpace(id: "A1", title: "Work", index: 1))
    let inSpace = PickTarget(target: Target(bundleID: arc.bundleID, profile: work.id), browser: arc, profile: work)
    #expect(Launcher.arcScriptArguments(for: url, in: inSpace) == [url.absoluteString, "A1", "Work", "1", "0"])
    #expect(Launcher.arguments(for: url, in: inSpace) == nil)
    // Private works without a space; plain Arc is a normal open.
    let privately = PickTarget(target: Target(bundleID: arc.bundleID, privateWindow: true), browser: arc, profile: nil)
    #expect(Launcher.arcScriptArguments(for: url, in: privately) == [url.absoluteString, "", "", "0", "1"])
    #expect(Launcher.arguments(for: url, in: privately) == nil)
    let plain = PickTarget(target: Target(bundleID: arc.bundleID), browser: arc, profile: nil)
    #expect(Launcher.arcScriptArguments(for: url, in: plain) == nil)
}

@Test func stripsSiteAndCustomTrackingParams() {
    func clean(_ s: String, _ custom: [String] = []) -> String {
        URLCleaner.clean(URL(string: s)!, unwrap: false, strip: true, custom: custom).absoluteString
    }
    #expect(clean("https://youtu.be/abc?si=XyZ&t=42") == "https://youtu.be/abc?t=42")
    #expect(clean("https://www.youtube.com/watch?v=abc&si=1&is=2") == "https://www.youtube.com/watch?v=abc")
    #expect(clean("https://music.youtube.com/watch?v=abc&si=1") == "https://music.youtube.com/watch?v=abc")
    // si/is are only tracking on YouTube.
    #expect(clean("https://example.com/?si=1&is=2") == "https://example.com/?si=1&is=2")
    #expect(clean("https://example.com/?ref=x&share_id=1&share_to=2&keep=1", ["Ref", "share_*"]) == "https://example.com/?keep=1")
    #expect(clean("https://shop.example.com/?src=x&q=1", ["example.com:src"]) == "https://shop.example.com/?q=1")
    #expect(clean("https://other.com/?src=x", ["example.com:src"]) == "https://other.com/?src=x")
    #expect(clean("https://other.com/?a=1", ["*"]) == "https://other.com/?a=1")
}

@Test func browserWithoutProfileUsesLastWindow() {
    let profiles = [BrowserProfile(id: "Default", name: "You", launch: .chromium(folder: "Default")),
                    BrowserProfile(id: "Profile 2", name: "Work", launch: .chromium(folder: "Profile 2"))]
    let helium = Browser(bundleID: "net.imput.helium", name: "Helium", appURL: URL(fileURLWithPath: "/x"), engine: .chromium, profiles: profiles)
    let anyWindow = PickTarget(target: Target(bundleID: helium.bundleID), browser: helium, profile: nil)
    #expect(anyWindow.subtitle == "Last used window")
    // A plain open: the running browser picks its last used window instead of a profile's.
    #expect(Launcher.arguments(for: URL(string: "https://x.com/a")!, in: anyWindow) == nil)
    let single = Browser(bundleID: "s", name: "S", appURL: URL(fileURLWithPath: "/x"), engine: .chromium, profiles: [profiles[0]])
    #expect(PickTarget(target: Target(bundleID: "s"), browser: single, profile: nil).subtitle == nil)
}

@Test func resolvesOnlyNewsletterTrackingLinks() {
    #expect(RedirectResolver.needsResolving(URL(string: "https://substack.com/redirect/4c03d51c?j=abc")!))
    #expect(RedirectResolver.needsResolving(URL(string: "https://mail.substack.com/redirect/2/abc")!))
    #expect(!RedirectResolver.needsResolving(URL(string: "https://substack.com/@someone")!))
    #expect(!RedirectResolver.needsResolving(URL(string: "https://example.substack.com/p/post")!))
    #expect(!RedirectResolver.needsResolving(URL(string: "http://substack.com/redirect/x")!))
    // What the redirect leads to is then cleaned as usual.
    let dest = URL(string: "https://x.com/a/status/1?utm_source=substack&utm_medium=email")!
    #expect(URLCleaner.clean(dest, unwrap: true, strip: true).absoluteString == "https://x.com/a/status/1")
}

private func site(_ d: String, _ bundle: String = "net.imput.helium", profile: String? = "servier") -> Rule {
    Rule(conditions: [Condition(field: .host, op: .isDomain, value: d)], target: Target(bundleID: bundle, profile: profile))
}

@Test func mergeSkipsOverDisjointRules() {
    let rules = [site("atlassian.net"), site("gitlab.com/x"), site("console.cloud.google.com", profile: "admop"),
                 site("microsoftonline.com"), site("msappproxy.net")]
    let groups = RuleMerger.suggestions(rules)
    #expect(groups.count == 1)
    #expect(groups[0].ids == [rules[0].id, rules[1].id, rules[3].id, rules[4].id])
    let merged = RuleMerger.merge(rules, groups[0])
    #expect(merged.count == 2)
    #expect(merged[0].id == rules[0].id && !merged[0].matchAll && merged[0].conditions.count == 4)
    // Every link still goes to the same place.
    let before = RuleEngine(rules: rules), after = RuleEngine(rules: merged)
    for u in ["https://a.atlassian.net", "https://gitlab.com/x/y", "https://gitlab.com/z", "https://console.cloud.google.com",
              "https://login.microsoftonline.com", "https://msappproxy.net", "https://example.com"] {
        #expect(before.firstMatch(ctx(u))?.target == after.firstMatch(ctx(u))?.target)
    }
    #expect(RuleMerger.split(merged, merged[0].id).count == 5)
}

@Test func mergeRespectsOverlapAndAndRules() {
    // google.com in between overlaps docs.google.com: moving it up would steal its links.
    let overlap = [site("x.com"), site("google.com", profile: "other"), site("docs.google.com")]
    #expect(RuleMerger.suggestions(overlap).isEmpty)
    // Unknown conditions (contains) are assumed to overlap.
    let unknown = [site("x.com"), Rule(conditions: [Condition(field: .url, op: .contains, value: "y")], target: nil), site("y.com")]
    #expect(RuleMerger.suggestions(unknown).isEmpty)
    // "All of" rules with several conditions can't be folded into an "any of" rule.
    var and = site("y.com"); and.conditions.append(Condition(field: .path, op: .startsWith, value: "/a"))
    #expect(RuleMerger.suggestions([site("x.com"), and]).isEmpty)
    // Adjacent, same target: fine.
    #expect(RuleMerger.suggestions([site("x.com"), site("y.com")]).count == 1)
}

@Test func mergeClearsAutoSiteNameButKeepsCustomName() {
    var auto = site("atlassian.net"); auto.name = "atlassian.net"
    let group1 = RuleMerger.suggestions([auto, site("gitlab.com")])[0]
    let mergedAuto = RuleMerger.merge([auto, site("gitlab.com")], group1)
    #expect(mergedAuto[0].name.isEmpty)

    var custom = site("atlassian.net"); custom.name = "Work"
    let group2 = RuleMerger.suggestions([custom, site("gitlab.com")])[0]
    let mergedCustom = RuleMerger.merge([custom, site("gitlab.com")], group2)
    #expect(mergedCustom[0].name == "Work")
}

@MainActor @Test func routerPrepareUnwrapsForMatchingEvenWhenUnwrapOff() {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("browthere-router-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ConfigStore(fileURL: file)
    store.config.unwrapRedirects = false
    store.config.stripTracking = false
    let router = Router(store: store, catalog: BrowserCatalog(store: store))
    let wrapped = URL(string: "https://www.google.com/url?q=https://github.com/org/repo&sa=D")!
    let (opened, matched) = router.prepare(wrapped)
    #expect(opened == wrapped)
    #expect(matched.absoluteString == "https://github.com/org/repo")
}

@MainActor @Test func pickerShortcutDigitsWorkOnQwertyAndAzerty() {
    #expect(PickerController.shortcutDigit(characters: "1", keyCode: 18) == 1)
    #expect(PickerController.shortcutDigit(characters: "9", keyCode: 25) == 9)
    // AZERTY top-row unshifted characters (&, é, ", ç) fall back to ANSI keyCodes.
    #expect(PickerController.shortcutDigit(characters: "&", keyCode: 18) == 1)
    #expect(PickerController.shortcutDigit(characters: "é", keyCode: 19) == 2)
    #expect(PickerController.shortcutDigit(characters: "ç", keyCode: 25) == 9)
    #expect(PickerController.shortcutDigit(characters: "0", keyCode: 29) == nil)
    #expect(PickerController.shortcutDigit(characters: "c", keyCode: 8) == nil)
}

@Test func stripTrackingPreservesPercentEncoding() {
    let raw = URL(string: "https://example.com/auth?redirect_uri=https%3A%2F%2Fapp.example.com%2Fcb%3Fa%3D1%26b%3D2&token=a%2Bb&utm_source=email")!
    let cleaned = URLCleaner.clean(raw, unwrap: false, strip: true)
    #expect(cleaned.absoluteString == "https://example.com/auth?redirect_uri=https%3A%2F%2Fapp.example.com%2Fcb%3Fa%3D1%26b%3D2&token=a%2Bb")
}

@Test func unwrapsProofpointAndAvoidsSafeLinksFalsePositive() {
    let v3 = URL(string: "https://urldefense.com/v3/__https://github.com/org/repo?utm_source=mail&id=7__;!!AbCdEf!")!
    #expect(URLCleaner.clean(v3, unwrap: true, strip: true).absoluteString == "https://github.com/org/repo?id=7")

    let v2 = URL(string: "https://urldefense.proofpoint.com/v2/url?u=https-3A__example.com_path-3Fid-3D42&d=DwMFaQ")!
    #expect(URLCleaner.clean(v2, unwrap: true, strip: false).absoluteString == "https://example.com/path?id=42")

    // Unrelated page mentioning "safelinks" in its path should not be unwrapped.
    let blog = URL(string: "https://blog.example.com/posts/about-safelinks?url=https%3A%2F%2Fother.com")!
    #expect(URLCleaner.clean(blog, unwrap: true, strip: false) == blog)
}

@Test func invalidRegexFailsClosedInMatchAllRule() {
    let conds = [
        Condition(field: .host, op: .isDomain, value: "github.com"),
        Condition(field: .path, op: .regex, value: "([invalid"),
    ]
    // "All of" must fail closed rather than silently dropping the broken regex.
    #expect(!RuleEngine.matches(rule(conds, all: true), ctx("https://github.com/repo")))
    // "Any of" still matches the valid branch.
    #expect(RuleEngine.matches(rule(conds, all: false), ctx("https://github.com/repo")))
}

@Test func domainNormalizationStripsPortAndQueryAndRejectsEmptyDomain() {
    #expect(RuleEngine.parseSite("https://gitlab.com:8443/my-group/") == ("gitlab.com", "/my-group"))
    #expect(RuleEngine.normalizeDomain("https://localhost:3000/app?x=1#top") == "localhost")

    let local = rule([Condition(field: .host, op: .isDomain, value: "localhost:3000")])
    #expect(RuleEngine.matches(local, ctx("http://localhost:3000/dashboard")))

    let emptySite = rule([Condition(field: .host, op: .isDomain, value: "www.")])
    #expect(!RuleEngine.matches(emptySite, LinkContext(url: URL(fileURLWithPath: "/tmp/index.html"), sourceApp: nil)))
}

@MainActor @Test func routerResolvesWrappedSubstackTrackingLinks() {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("browthere-substack-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ConfigStore(fileURL: file)
    let router = Router(store: store, catalog: BrowserCatalog(store: store))
    let wrapped = URL(string: "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fsubstack.com%2Fredirect%2F4c03d51c%3Fj%3Dabc&data=1")!
    #expect(router.resolvableURL(for: wrapped)?.absoluteString == "https://substack.com/redirect/4c03d51c?j=abc")
}

@MainActor @Test func corruptConfigIsBackedUpInsteadOfSilentReset() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("browthere-corrupt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("config.json")
    try Data("{ not valid json".utf8).write(to: file)

    let store = ConfigStore(fileURL: file)
    #expect(!store.isFirstLaunch)
    #expect(store.loadError != nil)
    let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    #expect(files.contains { $0.hasPrefix("config.backup-") && $0.hasSuffix(".json") })
}

@Test func customArgumentsProfileDoesNotAdvertisePrivateMode() {
    let chrome = Browser(bundleID: "com.google.Chrome", name: "Chrome", appURL: URL(fileURLWithPath: "/x"), engine: .chromium, profiles: [])
    let custom = BrowserProfile(id: "custom:1", name: "Custom", launch: .arguments("--flag {url}"), isCustom: true)
    let pick = PickTarget(target: Target(bundleID: chrome.bundleID, profile: custom.id, privateWindow: true), browser: chrome, profile: custom)
    #expect(!pick.supportsPrivate)
    #expect(Launcher.arguments(for: URL(string: "https://example.com")!, in: pick) == ["--flag", "https://example.com"])

    let ignored = PickTarget(target: Target(bundleID: chrome.bundleID), browser: chrome, profile: nil, hasMultipleProfiles: false)
    #expect(ignored.subtitle == nil)
}

@Test func firefoxProfilesDeduplicatesNames() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try """
    [Profile0]
    Name=work
    [Profile1]
    Name=work
    [Profile2]
    Name=personal
    """.write(to: dir.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)
    #expect(Discovery.firefoxProfiles(dir).map(\.name) == ["work", "personal"])
}
