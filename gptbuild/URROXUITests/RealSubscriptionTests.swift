import XCTest

final class RealSubscriptionTests: XCTestCase {
    private func marker(_ name: String, _ ok: Bool) {
        print("GPTQA|\(name)|\(ok ? "PASS" : "FAIL")")
    }

    private func wait(_ seconds: TimeInterval, until predicate: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if predicate() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        } while Date() < end
        return false
    }
    private func fields(_ element: XCUIElement) -> [String: String] {
        guard element.exists else { return [:] }
        return element.label.split(separator: ";").reduce(into: [:]) { result, part in
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { result[String(pair[0])] = String(pair[1]) }
        }
    }

    func testRealAccountAndPlayback() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let keys = ["IPTV_CODE", "IPTV_USER", "IPTV_PASS"]
        guard keys.allSatisfy({ !(env[$0] ?? "").isEmpty }) else {
            marker("secret_configuration", false)
            XCTFail("Required QA secrets missing")
            return
        }
        let app = XCUIApplication()
        app.launchArguments = ["--gpt-qa"]
        for key in keys { app.launchEnvironment[key] = env[key] }
        app.launch()
        defer { app.terminate() }
        let catalog = app.staticTexts["qa.catalog.status"]
        let ready = wait(180) {
            let values = fields(catalog)
            return values["loading"] == "0" && (Int(values["movies"] ?? "") ?? 0) > 0 &&
                (Int(values["series"] ?? "") ?? 0) > 0 && (Int(values["channels"] ?? "") ?? 0) > 0
        }
        marker("login_catalog", ready)
        XCTAssertTrue(ready, "Sign-in or catalog loading failed")
        let details = app.buttons["qa.details"]
        if details.exists {
            details.tap()
            let play = app.buttons["detail.play"]
            if !play.isHittable { app.swipeUp() }
            let ok = play.waitForExistence(timeout: 25)
            marker("movie_details", ok)
            XCTAssertTrue(ok)
            app.swipeRight()
            if !catalog.waitForExistence(timeout: 3) {
                let back = app.navigationBars.buttons.firstMatch
                if back.exists { back.tap() }
            }
            XCTAssertTrue(catalog.waitForExistence(timeout: 8), "Could not return from details")
        } else {
            marker("movie_details", false)
            XCTFail("Sample details action missing")
        }

        for engine in ["automatic", "avplayer", "mpv"] {
            let launch = app.buttons["qa.play." + engine]
            XCTAssertTrue(launch.waitForExistence(timeout: 10))
            launch.tap()
            let status = app.staticTexts["qa.player.status"]
            let advancing = wait(45) {
                let value = fields(status)
                return value["failed"] == "0" && (Int(value["position"] ?? "") ?? 0) >= 3
            }
            marker("playback_" + engine, advancing)
            XCTAssertTrue(advancing, "Playback did not advance")
            let before = fields(status)
            if engine != "automatic" { XCTAssertEqual(before["engine"], engine) }
            let tray = app.buttons["player.continue"]
            XCTAssertTrue(tray.waitForExistence(timeout: 5))
            tray.tap()
            let expanded = wait(8) {
                let value = fields(status)
                return value["tray"] == "1" && value["id"] == before["id"] &&
                    (Int(value["position"] ?? "") ?? 0) > (Int(before["position"] ?? "") ?? 0)
            }
            marker("continue_" + engine, expanded)
            XCTAssertTrue(expanded, "Expansion changed session or interrupted time")
            tray.tap()
            let volume = app.buttons["player.volume"]
            XCTAssertTrue(volume.waitForExistence(timeout: 5))
            volume.tap()
            let mute = app.buttons["player.mute"]
            let controls = mute.waitForExistence(timeout: 5)
            marker("volume_" + engine, controls)
            XCTAssertTrue(controls)
            mute.tap(); mute.tap(); volume.tap()
            let close = app.buttons["player.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
            let closed = wait(15) { !status.exists && launch.exists }
            marker("close_" + engine, closed)
            XCTAssertTrue(closed, "Previous session did not release; aborting further streams")
            // Give the provider time to observe closure; never overlap playback attempts.
            Thread.sleep(forTimeInterval: 5)
        }
    }
}
