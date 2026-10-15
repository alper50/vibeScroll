import XCTest
@testable import VibeScrollCore

final class PromptSubmitTests: XCTestCase {
    func testEachAgentsSubmitEventIsRecognised() {
        XCTAssertTrue(PromptSubmit.matches(agent: .claude, eventName: "UserPromptSubmit"))
        XCTAssertTrue(PromptSubmit.matches(agent: .codex, eventName: "UserPromptSubmit"))
        XCTAssertTrue(PromptSubmit.matches(agent: .cursor, eventName: "beforeSubmitPrompt"))
        XCTAssertTrue(PromptSubmit.matches(agent: .gemini, eventName: "BeforeAgent"))
        XCTAssertTrue(PromptSubmit.matches(agent: .copilot, eventName: "UserPromptSubmitted"))
        XCTAssertTrue(PromptSubmit.matches(agent: .kiroCLI, eventName: "userPromptSubmit"))
        XCTAssertTrue(PromptSubmit.matches(agent: .windsurf, eventName: "pre_user_prompt"))
        XCTAssertTrue(PromptSubmit.matches(agent: .grok, eventName: "user_prompt_submit"))
    }

    func testToolCallsAreNotPrompts() {
        // Both map to `working`; only one is you asking.
        XCTAssertFalse(PromptSubmit.matches(agent: .claude, eventName: "PreToolUse"))
        XCTAssertFalse(PromptSubmit.matches(agent: .cursor, eventName: "preToolUse"))
        XCTAssertFalse(PromptSubmit.matches(agent: .gemini, eventName: "BeforeTool"))
    }

    func testOneAgentsNameDoesNotLeakIntoAnother() {
        XCTAssertFalse(PromptSubmit.matches(agent: .cursor, eventName: "UserPromptSubmit"))
        XCTAssertFalse(PromptSubmit.matches(agent: .claude, eventName: "beforeSubmitPrompt"))
        XCTAssertFalse(PromptSubmit.matches(agent: .opencode, eventName: "session.created"))
    }
}
