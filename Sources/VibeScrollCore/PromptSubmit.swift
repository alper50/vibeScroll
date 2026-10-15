import Foundation

/// Whether a hook event is the user sending a prompt.
///
/// Each agent names the moment differently, and for some it is the only event
/// that marks a new turn. Kept apart from `StateMapper`, which folds these into
/// `working` along with every tool call — the sound wants the one event, not
/// the state.
public enum PromptSubmit {
    public static func matches(agent: AgentKind, eventName: String) -> Bool {
        switch agent {
        case .claude, .codex, .droid:
            return eventName == "UserPromptSubmit"
        case .copilot:
            return eventName == "UserPromptSubmit" || eventName == "UserPromptSubmitted"
        case .kiroCLI:
            return eventName == "userPromptSubmit" || eventName == "UserPromptSubmit"
        case .gemini:
            return eventName == "BeforeAgent"
        case .cursor:
            return eventName == "beforeSubmitPrompt"
        case .windsurf:
            return eventName == "pre_user_prompt"
        case .antigravity:
            return eventName == "PreInvocation"
        case .pi:
            return eventName == "agent_start"
        case .grok:
            return eventName == "user_prompt_submit"
        // OpenCode reports a session, not a turn; the wrapper and unknown
        // agents report nothing that means "you just asked".
        case .opencode, .cli, .unknown:
            return false
        }
    }
}
