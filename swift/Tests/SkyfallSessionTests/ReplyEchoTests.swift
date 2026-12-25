import Foundation
import SkyfallCore
import Testing
@testable import SkyfallSession

@Suite struct ReplyEchoTests {
    private func echo(_ reply: String, ended: Double? = nil) -> ReplyEcho {
        var echo = ReplyEcho()
        echo.started(reply, atMs: 1000)
        if let ended { echo.ended(atMs: ended) }
        return echo
    }

    @Test("Its own words are dropped, also misheard ones", arguments: [
        "Done, opened Safari.", "opened Safari", "Done.",
    ])
    func ownWords(heard: String) {
        #expect(echo("Done — opened Safari").judge(heard, speechBeganMs: 1200) == .echo)
    }

    @Test("A long reply that was partly misheard is still the reply")
    func misheard() {
        let reply = echo("The page is about the history of the Polish railway")
        #expect(reply.judge("the page is about a history of polish railway", speechBeganMs: 1200) == .echo)
    }

    @Test("A confirmation without its endings is no request", arguments: [
        ("Done — pressed Command T", "Done. Press."), ("Done — pressed Return", "Done. Press return."),
        ("Done — opened Safari", "Done. Open Safari."), ("Done — opened Safari", "当Open Safari。"),
        ("Done — scrolled down", "Then scroll."), ("Done — scrolled down", "单手打。"),
        ("Done — pressed Command W", "Downpressed."), ("Done — pressed Command W", "Press command W."),
        ("Done — pressed Command T", "Don't press command T."), ("Done — clicked Archive", "Then click Archive."),
    ])
    func confirmation(reply: String, heard: String) {
        #expect(echo(reply).judge(heard, speechBeganMs: 1200) == .echo)
    }

    @Test("A request during a confirmation counts", arguments: [
        "Open Notes", "Close Safari", "New tab", "Scroll down", "Press return", "No", "Down",
    ])
    func requestOverConfirmation(heard: String) {
        #expect(echo("Done — opened Safari").judge(heard, speechBeganMs: 1200) == .user)
    }

    @Test("Stop after a confirmation stops, but not the button of that name")
    func stopOverConfirmation() {
        #expect(echo("Done — opened Safari").judge("Done. Open Safari. Stop.", speechBeganMs: 1200) == .stopOverEcho)
        #expect(echo("Done — clicked Stop").judge("Done. Click stop.", speechBeganMs: 1200) == .echo)
    }

    @Test("A piece of a long answer is known by its letters", arguments: [
        "E-mails from GitHub.", "Arrived from Krakow.", "Linked in and Spotify", "three emails from git hub",
    ])
    func piece(heard: String) {
        let reply = echo("You have three emails from GitHub, LinkedIn and Spotify. They arrived from Kraków.")
        #expect(reply.judge(heard, speechBeganMs: 1200) == .echo)
    }

    @Test("A request during a long answer counts", arguments: [
        "Open the first one", "Click reply", "Open Spotify settings", "Yes", "Scroll down", "Archive them all", "Close the window",
    ])
    func requestOverAnswer(heard: String) {
        let reply = echo("You have three emails from GitHub, LinkedIn and Spotify. They arrived from Kraków.")
        #expect(reply.judge(heard, speechBeganMs: 1200) == .user)
    }

    private func aloud(_ reply: String, ended: Double? = nil) -> ReplyEcho {
        var echo = ReplyEcho()
        echo.started(reply, atMs: 1000, aloud: true)
        if let ended { echo.ended(atMs: ended) }
        return echo
    }

    @Test("Over speakers nothing but stop, yes and no is taken", arguments: [
        ("Open Notes", ReplyEcho.Heard.echo), ("系统。", .echo), ("Tăng cường ta", .echo), ("Click the second one please", .echo),
        ("Stop.", .user), ("Yes.", .user), ("No", .user), ("tak", .user), ("the mails are stop", .stopOverEcho),
    ])
    func speakers(heard: String, verdict: ReplyEcho.Heard) {
        #expect(aloud("You have three emails.").judge(heard, spoken: 1500...2500) == verdict)
    }

    @Test("A request after the reply, or mostly before it, counts")
    func aroundReply() {
        let reply = aloud("You have three emails.", ended: 3000)
        #expect(reply.judge("Open Notes", spoken: 3500...4300) == .user)
        #expect(reply.judge("Open Notes", spoken: 3300...4300) == .user)
        #expect(reply.judge("Open Notes", spoken: 2600...3600) == .echo)
        #expect(reply.judge("Open Notes", spoken: 100...1200) == .user)
    }

    @Test("A piece that is decoded after the next reply began is still known", arguments: [true, false])
    func decodedLate(aloud: Bool) {
        var echo = ReplyEcho()
        echo.started("You have three emails from GitHub.", atMs: 1000, aloud: aloud)
        echo.started("Done — opened Safari", atMs: 6000, aloud: aloud)
        #expect(echo.judge("three emails from GitHub", spoken: 2000...3500) == .echo)
        echo.ended(atMs: 8000)
        #expect(echo.judge("Done. Open Safari.", spoken: 6500...7800) == .echo)
        #expect(echo.judge("three emails from GitHub", spoken: 9000...10000) == .user)
    }

    @Test("Chinese said over an English question counts")
    func chineseAnswer() {
        #expect(echo("Which one do you mean?").judge("第一个", speechBeganMs: 1200) == .user)
    }

    @Test("The user talking over a reply counts", arguments: [
        "Stop.", "Yes.", "Open Notes", "Click the second one please",
    ])
    func user(heard: String) {
        #expect(echo("Done — opened Safari").judge(heard, speechBeganMs: 1200) == .user)
    }

    @Test("A stop at the end of the echo still stops")
    func stopOverEcho() {
        #expect(echo("The page is about trains").judge("the page is about stop", speechBeganMs: 1200) == .stopOverEcho)
        let longReply = echo("The page is about the history of the Polish railway")
        #expect(
            longReply.judge("the page is about the history of the Polish railway please stop", speechBeganMs: 1200)
                == .stopOverEcho
        )
    }

    @Test("Chinese replies keep Latin words and number folding intact")
    func chineseTokens() {
        #expect(ReplyEcho.tokens("打开Safari，按seven。") == ["打", "开", "safari", "按", "7"])
        #expect(ReplyEcho.tokens("已打开Safari") == ["已", "打", "开", "safari"])
        #expect(ReplyEcho.tokens("已打开 Safari") == ["已", "打", "开", "safari"])
    }

    @Test("RequestGate keeps Chinese answer words whole")
    func chineseAnswersStayWhole() {
        for text in ["可以", "好的"] {
            #expect(RequestGate.tokens(text) == [text])
            #expect(RequestGate.isAnswer(text))
            #expect(!RequestGate.isNegative(text))
        }
        #expect(RequestGate.isAnswer("不可以"))
        #expect(RequestGate.isNegative("不可以"))
        #expect(!RequestGate.isAnswer("不要打开"))
    }

    @Test("Chinese stop words work in RequestGate and parseRequest", arguments: [
        "停一下", "别说了", "別說了",
    ])
    func chineseNewStopWords(_ phrase: String) {
        #expect(RequestGate.isStop(phrase))
        #expect(RequestGate.isStop(phrase + "！"))
        #expect(parseRequest(phrase) == .single(.sessionControl(verb: "stop")))
    }

    @Test("Negated stops and longer commands are not interruptions", arguments: [
        "不要停", "不要停一下", "不要别说了", "停止播放音乐", "取消订阅", "不可以", "不要打开",
    ])
    func chineseNonStops(_ text: String) {
        #expect(!RequestGate.isStop(text))
        #expect(echo("已经打开 Safari").judge(text, speechBeganMs: 1200) == .user)
    }

    @Test("An unspaced Chinese reply can be shortened while a new request still counts")
    func chineseEcho() {
        let reply = echo("已经为你打开了备忘录", ended: 2000)
        for heard in ["已经打开备忘录", "已经为你打开了备忘录。", "备忘录"] {
            #expect(reply.judge(heard, speechBeganMs: 1200) == .echo)
            #expect(reply.judge(heard, speechBeganMs: 2400) == .echo)
            #expect(reply.judge(heard, speechBeganMs: 2401) == .user)
        }
        for heard in ["打开日历", "别打开备忘录", "关闭备忘录", "备忘录已经打开", "已录", "取消订阅"] {
            #expect(reply.judge(heard, speechBeganMs: 1200) == .user)
        }
        #expect(echo("已打开Safari").judge("已打开 Safari", speechBeganMs: 1200) == .echo)
        #expect(echo("已经暂停下载").judge("已经暂停下载", speechBeganMs: 1200) == .echo)
        #expect(echo("已经暂停下载").judge("已经暂停下载停一下", speechBeganMs: 1200) == .stopOverEcho)
    }

    @Test("Chinese and English stops interrupt mixed echo in both directions", arguments: [
        "停止", "停一下", "别说了", "別說了", "Stop", "Hold on", "Never mind",
    ])
    func mixedStopOverEcho(_ phrase: String) {
        let zhReply = echo("已经打开 Safari")
        #expect(RequestGate.isStop(phrase))
        #expect(zhReply.judge("已经" + phrase + "打开 Safari", speechBeganMs: 1200) == .stopOverEcho)
        #expect(zhReply.judge("已经打开 Safari " + phrase, speechBeganMs: 1200) == .stopOverEcho)
        #expect(zhReply.judge("已经" + phrase + "打开 Mail", speechBeganMs: 1200) == .user)
    }

    @Test("Chinese stop interrupts an English reply and stops stand alone", arguments: [
        "停一下", "别说了", "別說了",
    ])
    func chineseStopOverEnglishAndStandalone(_ phrase: String) {
        #expect(echo("Done — opened Safari").judge("Done opened Safari " + phrase, speechBeganMs: 1200) == .stopOverEcho)
        #expect(echo("已经为你打开了备忘录").judge(phrase, speechBeganMs: 1200) == .user)
    }

    @Test("Negated stops do not fire when the reply itself contains the negation")
    func negatedStopOverMatchingReply() {
        #expect(echo("不要关闭窗口").judge("不要停", speechBeganMs: 1200) == .user)
        #expect(echo("不要关闭窗口").judge("不要停一下", speechBeganMs: 1200) == .user)
        #expect(echo("不要暂存文件").judge("不要暂停", speechBeganMs: 1200) == .user)
        #expect(echo("别关闭窗口").judge("别停", speechBeganMs: 1200) == .user)
        #expect(echo("不要 don't close Safari").judge("don't stop", speechBeganMs: 1200) == .user)
        #expect(echo("不要关闭窗口").judge("不要关闭窗口停一下", speechBeganMs: 1200) == .stopOverEcho)
        #expect(echo("要不要打开窗口").judge("要不要停一下", speechBeganMs: 1200) == .stopOverEcho)
    }

    @Test("Chinese confirmation and trailing-stop boundaries stay accurate")
    func chineseTailAndConfirmationBoundaries() {
        #expect(echo("Done — opened Safari").judge("当Open Safari 停一下", speechBeganMs: 1200) == .stopOverEcho)
        #expect(echo("Done — opened Safari").judge("他让我在路边停一下", speechBeganMs: 1200) == .echo)
        #expect(echo("Done — opened Safari").judge("Done. Open Safari. 不要 停", speechBeganMs: 1200) == .echo)
        #expect(echo("好的，已打开").judge("好的", speechBeganMs: 1200) == .echo)
        #expect(echo("Done — clicked 停止").judge("当 clicked 停止", speechBeganMs: 1200) == .user)
    }

    @Test("Chinese over speakers suppresses echo and negated stops while keeping real stops")
    func chineseSpeakerMode() {
        #expect(aloud("已经为你打开了备忘录").judge("已经打开备忘录", spoken: 1500...2500) == .echo)
        #expect(aloud("已经为你打开了备忘录").judge("已经打开备忘录别说了", spoken: 1500...2500) == .stopOverEcho)
        #expect(aloud("Done — opened Safari").judge("Done opened Safari 停一下", spoken: 1500...2500) == .stopOverEcho)
        #expect(aloud("已经为你打开了备忘录").judge("不要停一下", spoken: 1500...2500) == .echo)
        #expect(aloud("已经为你打开了备忘录").judge("已经打开备忘录不要停一下", spoken: 1500...2500) == .echo)
        #expect(aloud("已经为你打开了备忘录").judge("他让我在路边停一下", spoken: 1500...2500) == .echo)
        #expect(aloud("已经为你打开了备忘录").judge("停一下", spoken: 1500...2500) == .user)
        #expect(aloud("You have three emails.").judge("the mails are 不要 停", spoken: 1500...2500) == .echo)
        #expect(aloud("You have three emails.").judge("the mails are don't stop", spoken: 1500...2500) == .echo)
    }

    @Test("A late-decoded Chinese reply piece is judged against its own window", arguments: [true, false])
    func chineseDecodedLate(aloud: Bool) {
        var echo = ReplyEcho()
        echo.started("已经为你打开了备忘录", atMs: 1000, aloud: aloud)
        echo.started("Done — opened Safari", atMs: 6000, aloud: aloud)
        #expect(echo.judge("已经打开备忘录", spoken: 2000...3500) == .echo)
        #expect(echo.judge("已经打开备忘录别说了", spoken: 2000...3500) == .stopOverEcho)
        echo.ended(atMs: 8000)
        #expect(echo.judge("已经打开备忘录", spoken: 9000...10000) == .user)
    }

    @Test("Japanese replies with kanji filter echo and preserve new requests")
    func japaneseKanjiRegression() {
        let reply = echo("設定を開きました")
        #expect(reply.judge("設定を開きました", speechBeganMs: 1200) == .echo)
        #expect(reply.judge("開きました", speechBeganMs: 1200) == .echo)
        #expect(reply.judge("設定を閉じました", speechBeganMs: 1200) == .user)
    }

    @Test("The same words count when no reply was playing")
    func afterwards() {
        let reply = echo("Done — opened Safari", ended: 2000)
        #expect(reply.judge("opened Safari", speechBeganMs: 2200) == .echo)
        #expect(reply.judge("opened Safari", speechBeganMs: 2500) == .user)
        #expect(reply.judge("opened Safari", speechBeganMs: 900) == .user)
        #expect(ReplyEcho().judge("opened Safari", speechBeganMs: 900) == .user)
    }
}
