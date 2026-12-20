import Foundation

precondition(AppLanguage.resolve([]) == .english)
for tag in ["zh-Hans", "zh-Hans-CN", "zh-CN", "zh-SG", "zh"] {
    precondition(AppLanguage.resolve([tag, "en"]) == .simplifiedChinese, tag)
}
for tag in ["en", "en-GB", "fr-FR", "ja", "zh-Hant", "zh-TW", "de", "ko", "ar", ""] {
    precondition(AppLanguage.resolve([tag, "zh-Hans"]) == .english, tag)
}

let expected = ProcessInfo.processInfo.environment["EXPECTED_LANGUAGE"]!
precondition(AppLanguage.current.rawValue == expected)
let english = expected == "en"
precondition(L("app.name") == (english ? "PhonoCove" : "留声湾"))
precondition(L("menu.addMusic") == (english ? "Add Music…" : "添加音乐…"))
precondition(trackCountText(1) == (english ? "1 track" : "1 首"))
precondition(trackCountText(2) == (english ? "2 tracks" : "2 首"))
precondition(albumCountText(1) == (english ? "1 album" : "1 张"))
precondition(playCountText(2) == (english ? "2 plays" : "2 次"))
precondition(artistDisplayName("未知艺人") == (english ? "Unknown Artist" : "未知艺人"))
precondition(artistDisplayName("林海 / 100%") == "林海 / 100%")
let device = "USB 100% %2$@"
let report = L("dop.confirmSupport", device)
precondition(report.contains(device) && report.contains("DoP"))
let summary = L("backup.restoreSummary", 2, 4, 5, 7, "extra text", "more details")
for token in ["2", "4", "5", "7", "extra text", "more details"] {
    precondition(summary.contains(token))
}
precondition(!summary.contains("$@"))
precondition(L("dop.volumeWarning", "123").contains(english ? "Remove your headphones" : "摘下耳机"))
let low = L("dop.lowPCMWarning", "8%")
precondition(low.contains("8%") && low.contains(english ? "Remove your headphones" : "摘下耳机"))
print("Language and formatting checks passed for \(expected)")
