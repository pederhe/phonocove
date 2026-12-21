import Foundation

let provider = MusicProvider.agy
let sample = "アーティスト\n测试"
let wire = try provider.input(sample)
let sent = try JSONSerialization.jsonObject(with: wire) as! [String:Any]
precondition((sent["message"] as! [String:String])["content"] == sample)
let event = #"{"event":"result","result":{"status":"SUCCESS","response":"{}"}}"#
let answer = try provider.response(Data(("{\"event\":\"init\"}\n" + event + "\n").utf8))
precondition(answer == Data("{}".utf8))
for provider in MusicProvider.allCases {
    let arguments = provider.arguments.joined(separator: " ")
    precondition(!arguments.contains("dangerously") && !arguments.contains(sample))
}
func checkRunner() throws {
    let cli = MusicCLI()
    let data = try cli.run(URL(fileURLWithPath: "/bin/cat"), arguments: [], input: wire, timeout: 3)
    precondition(data == wire)
    let sleep = URL(fileURLWithPath: "/bin/sleep")
    let started = ProcessInfo.processInfo.systemUptime
    do { _ = try cli.run(sleep, arguments: ["10"], input: Data(), timeout: 0.2); fatalError() }
    catch MusicCLI.Failure.timeout {}
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { cli.cancel() }
    do { _ = try cli.run(sleep, arguments: ["10"], input: Data(), timeout: 5); fatalError() }
    catch MusicCLI.Failure.cancelled {}
    precondition(ProcessInfo.processInfo.systemUptime - started < 3)
    do { _ = try MusicCLI().run(URL(fileURLWithPath: "/usr/bin/yes"), arguments: [], input: Data(), timeout: 5); fatalError() }
    catch MusicCLI.Failure.invalid {}
    print("Recommendation CLI: stdin, streaming envelope, output limit, timeout and cancellation passed")
}
try checkRunner()

let fixture = #"{"picks":[{"id":0,"reason":"bad"},{"id":2,"reason":"test"},{"id":2,"reason":"dup"},{"id":7,"reason":"missing"}]}"#
let picked = try MusicPlan.validated(Data(fixture.utf8), keys: [["A"], ["B"]])
precondition(picked.choices.count == 1 && picked.choices.first?.keys == ["B"])
for text in ["", "[]", "crash", #"{"picks":[{"id":-1,"reason":"bad"}]}"#] {
    precondition((try? MusicPlan.validated(Data(text.utf8), keys: [["A"]])) == nil)
}
precondition(MusicCandidate.label("/library/record/album").isEmpty)
let cacheFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: cacheFile) }
var cache = MusicCache(daily: picked)
precondition(cache.autoDue)
cache.lastAttempt = Date()
try cache.write(cacheFile)
let loaded = MusicCache.read(cacheFile)
precondition(!loaded.autoDue && loaded.daily?.choices.first?.reason == "test")
print("Recommendation cache: bad IDs, duplicate picks, path redaction, daily budget and round trip passed")
let ideas = Data(#"""
{"picks":[{"id":1,"reason":"ok"}],"stationIdeas":[
  {"text":"   ","anchor":1},{"text":"/music/path/test","anchor":2},
  {"text":"missing","anchor":99},{"text":"invalid","anchor":0},
  {"text":"  Evening jazz  ","anchor":2},{"text":"evening JAZZ","anchor":1},
  {"text":"Forgotten\nrecords","anchor":1}
]}
"""#.utf8)
let albums = [["A"], ["B", "C"]]
cache.daily = try MusicPlan.validated(ideas, keys: albums, ideaLanguage: "en")
try cache.write(cacheFile)
let savedIdeas = MusicCache.read(cacheFile).daily!.stationIdeas!
precondition(savedIdeas.language == "en" && savedIdeas.suggestions.map(\.text) == ["Evening jazz", "Forgotten records"])
precondition(savedIdeas.suggestions.map(\.anchor) == ["B", "A"])
let invalidIdeas = Data(#"{"picks":[{"id":1,"reason":"ok"}],"stationIdeas":"bad"}"#.utf8)
let validPicks = try MusicPlan.validated(invalidIdeas, keys: albums, ideaLanguage: "en")
precondition(validPicks.stationIdeas == nil && validPicks.choices.first?.reason == "ok")
let stationOnly = try MusicPlan.validated(ideas, keys: albums)
precondition(stationOnly.stationIdeas == nil && loaded.daily?.stationIdeas == nil)
print("Station ideas: legacy cache, optional response, anchor validation, cleanup and persistence passed")
var taste = MusicTaste(note: "trio")
let label = MusicCandidate(id: 1, album: "River", artist: "A", genre: "Jazz", year: 1999, favorite: false,
                           stars: 0, priorPlays: 0, recent: false, songs: 1, minutes: 2)
let suggestion = MusicPlan(choices: [], taste: "Jazz", seeds: [1, 999])
taste.learn(suggestion, from: [label], evidence: [])
precondition(taste.hypothesis.isEmpty)
taste.learn(suggestion, from: [label], evidence: ["A"])
precondition(taste.matches(label) && taste.artists == ["A"] && taste.note == "trio")
print("Music memory: evidence checks, candidate-only rules and personal note passed")
let station = MusicStation(request: "Jazz", plan: suggestion, labels: [label])
precondition(station.artists == ["A"] && station.genres == ["Jazz"])
precondition(cache.saveStation(station) && cache.saveStation(station) && cache.stations?.count == 1)
try cache.write(cacheFile)
precondition(MusicCache.read(cacheFile).stations?.first?.id == station.id)
for i in 1...8 {
    var another = station
    another.request = String(i)
    precondition(cache.saveStation(another) == (i < 8))
}
let order = cache.stations!.map(\.request)
let refresh = MusicStation(request: "Jazz", plan: suggestion, labels: [label])
precondition(cache.saveStation(refresh) && cache.stations!.map(\.request) == order)
precondition(cache.stations?.last?.id == refresh.id)
print("Stations: local rules, cache, replacement and storage limit passed")

func rpc(_ method: String, _ params: MusicRPC.Object = [:]) throws -> MusicRPC.Object {
    let obj: MusicRPC.Object = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
    let wire = try JSONSerialization.data(withJSONObject: obj)
    let data = MusicRPC.reply(wire) { data in
        if data == MusicRPC.permissionsRequest { return try! JSONEncoder().encode(MCPPermissions(music: true)) }
        precondition(!String(decoding: data, as: UTF8.self).contains("privateNote"))
        return Data("{}".utf8)
    }
    return try JSONSerialization.jsonObject(with: data!) as! MusicRPC.Object
}
let handshake = try rpc("initialize", ["protocolVersion": "2025-11-25"])
precondition((handshake["result"] as? MusicRPC.Object)?["protocolVersion"] as? String == "2025-11-25")
let identity = (handshake["result"] as? MusicRPC.Object)?["serverInfo"] as? MusicRPC.Object
precondition(identity?["name"] as? String == "phonocove")
let discovery = try rpc("server/discover")
precondition((discovery["result"] as? MusicRPC.Object)?["resultType"] as? String == "complete")
let listed = try rpc("tools/list")
precondition(((listed["result"] as? MusicRPC.Object)?["tools"] as? [MusicRPC.Object])?.count == 3)
let mutation = try rpc("tools/call", ["name": "play"])
precondition(mutation["error"] != nil)
let valid = try rpc("tools/call", ["name": "search_library", "arguments": ["query":"jazz"], "privateNote": "skip"])
precondition((valid["result"] as? MusicRPC.Object)?["isError"] as? Bool == false)
print("Music MCP: discovery, initialization, read-only tools, minimal payload passed")
for mask in 0..<16 {
    var access = MCPPermissions(music: mask & 1 != 0, metadata: mask & 2 != 0, proposals: mask & 4 != 0)
    access.agent = mask & 8 != 0
    var expected = Set<String>()
    if access.agent { expected.formUnion(DiscoveryProtocol.names) }
    if access.music || access.agent { expected.formUnion(["search_library", "get_audio_features", "get_music_profile"]) }
    if access.metadata { expected.formUnion(MetadataProtocol.reads) }
    if access.proposals {
        expected.formUnion(MetadataProtocol.submission)
        expected.insert("validate_changes")
        if access.metadata { expected.insert("get_change_set") }
    }
    let request = Data(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#.utf8)
    let reply = MusicRPC.reply(request) { input in
        precondition(input == MusicRPC.permissionsRequest)
        return try! JSONEncoder().encode(access)
    }
    let result = try JSONSerialization.jsonObject(with: reply!) as! MusicRPC.Object
    let tools = (result["result"] as! MusicRPC.Object)["tools"] as! [MusicRPC.Object]
    precondition(Set(tools.compactMap { $0["name"] as? String }) == expected && tools.count == expected.count)
    precondition(!access.allows("apply_changes"))
}
let oldAccess = try JSONDecoder().decode(MCPPermissions.self, from: Data(#"{"music":true,"metadata":false,"proposals":false}"#.utf8))
precondition(!oldAccess.agent && !oldAccess.allows("get_track_files") && !oldAccess.allows("save_playlist"))
for tool in DiscoveryProtocol.tools {
    let name = tool["name"] as! String
    guard DiscoveryProtocol.recommendations.contains(name) else { continue }
    let annotations = tool["annotations"] as! [String: Bool]
    let sendsToProvider = name == "create_station" || name == "start_ai_recommendations"
    precondition(!oldAccess.allows(name))
    precondition(annotations["openWorldHint"] == sendsToProvider && annotations["readOnlyHint"] == !sendsToProvider)
    precondition(annotations["destructiveHint"] == sendsToProvider)
}
for (tool, args) in [
    ("start_ai_recommendations", #"{}"#),
    ("start_ai_recommendations", #"{"provider":"unknown"}"#),
    ("start_ai_recommendations", #"{"provider":"agy","scope":"window"}"#),
    ("start_ai_recommendations", #"{"provider":"codex","command":"foo"}"#),
    ("create_station", #"{"request":"Jazz"}"#),
    ("create_station", #"{"provider":"claude","request":""}"#),
    ("create_station", "{\"provider\":\"codex\",\"request\":\"\(String(repeating: "乐", count: 201))\"}"),
    ("get_recommendations", #"{"refresh":true}"#),
    ("list_stations", #"{"create":true}"#)
] {
    let req = MusicRPC.Request(Data("{\"name\":\"\(tool)\",\"arguments\":\(args)}".utf8))!
    precondition(!DiscoveryProtocol.accepts(req), args)
}
for (args, ok) in [(#"{"offset":-1}"#, false), (#"{"offset":true}"#, false), (#"{"offset":2}"#, true)] {
    let req = MusicRPC.Request(Data("{\"name\":\"list_categories\",\"arguments\":\(args)}".utf8))!
    precondition(DiscoveryProtocol.accepts(req) == ok, args)
}
// Exercise the public examples against the real schemas, including nested
// filters, without needing any particular agent, running app or audio files.
let recipes = try String(contentsOfFile: "skills/phonocove/references/tools.md", encoding: .utf8)
let samples = recipes.components(separatedBy: "```json\n").dropFirst().map {
    String($0.components(separatedBy: "\n```")[0])
}
let sampleNames = ["start_ai_recommendations", "create_station", "set_music_features", "preview_category"]
precondition(samples.count == sampleNames.count)
for (name, sample) in zip(sampleNames, samples) {
    let req = MusicRPC.Request(Data("{\"name\":\"\(name)\",\"arguments\":\(sample)}".utf8))!
    precondition(DiscoveryProtocol.accepts(req))
}
let stopped = MusicRPC.reply(Data(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#.utf8)) { _ in nil }
precondition(String(decoding: stopped!, as: UTF8.self).contains(#""tools":[]"#))
precondition(MusicCandidate.label("AC/DC") == "AC/DC" && MusicCandidate.label(" ~/Music").isEmpty)
print("MCP: all sixteen local permission combinations and disabled service passed")
