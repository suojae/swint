import Foundation

public struct AvoidSideEffectInBodyRule: Rule {
  public init() {}

  public let id = "avoid_side_effect_in_body"
  public let summary =
    "Avoid direct side effects in SwiftUI body. Move work to task/onAppear/onChange or event callbacks."

  public func diagnose(in file: SourceFile) -> [Diagnostic] {
    BodySideEffectScanner(file: file, ruleID: id).run()
  }
}

private struct BodySideEffectScanner {
  private enum BlockKind {
    case body
    case regular
    case suppressed
    case other
  }

  private struct PendingBody {
    var hasViewType: Bool
  }

  private static let ignoredLinePrefixes = [
    ".", "#", "@", "}", ")", "]", "case ", "default", "else", "if ",
    "guard ", "switch ", "for ", "while ", "repeat", "do", "catch", "defer",
    "let ", "var ", "func ", "init", "subscript", "enum ", "struct ", "class ",
    "protocol ", "extension ", "return",
  ]

  private static let suspiciousVerbs = [
    "append", "async", "asyncAfter", "cancel", "delete", "dismiss", "emit",
    "error", "fetch", "hide", "info", "insert", "load", "log", "mutate",
    "navigate", "notify", "notice", "open", "openURL", "pause", "play", "pop",
    "post", "present", "push", "record", "refresh", "reload", "remove",
    "report", "request", "resume", "run", "save", "send", "show", "signIn",
    "signOut", "start", "stop", "submit", "sync", "track", "trigger", "update",
    "warning", "withAnimation", "write",
  ]

  private let file: SourceFile
  private let ruleID: String

  init(file: SourceFile, ruleID: String) {
    self.file = file
    self.ruleID = ruleID
  }

  func run() -> [Diagnostic] {
    let sanitizedLines = sanitize(file.content).split(
      separator: "\n",
      omittingEmptySubsequences: false
    ).map(String.init)

    var diagnostics: [Diagnostic] = []
    var blockStack: [BlockKind] = []
    var pendingBody: PendingBody?

    for (index, line) in sanitizedLines.enumerated() {
      let lineNumber = index + 1

      if isInsideActiveBody(blockStack),
         let column = suspiciousColumn(in: line) {
        diagnostics.append(
          Diagnostic(
            filePath: file.path,
            line: lineNumber,
            column: column,
            ruleID: ruleID,
            message:
              "Avoid direct side effects in SwiftUI body. Move work to .task, .onAppear, .onChange, or an explicit event callback."
          )
        )
      }

      updatePendingBodyState(for: line, pendingBody: &pendingBody)
      processBraces(in: line, blockStack: &blockStack, pendingBody: &pendingBody)
    }

    return diagnostics
  }

  private func isInsideActiveBody(_ stack: [BlockKind]) -> Bool {
    stack.contains(.body) && !stack.contains(.suppressed)
  }

  private func suspiciousColumn(in line: String) -> Int? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return nil }

    if Self.ignoredLinePrefixes.contains(where: { trimmed.hasPrefix($0) }) {
      return nil
    }

    if let range = assignmentRange(in: line) {
      return column(fromUTF16Offset: range.location, in: line)
    }

    if let match = callMatch(in: line),
       shouldReportCall(head: match.head) {
      return column(fromUTF16Offset: match.location, in: line)
    }

    return nil
  }

  private func assignmentRange(in line: String) -> NSRange? {
    let pattern =
      #"^\s*(?:self\.)?[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*|\[[^\]]+\])*\s*(?:=|\+=|-=|\*=|/=|%=)\s*[^=]"#
    return firstMatch(pattern: pattern, in: line)?.range
  }

  private func callMatch(in line: String) -> (head: String, location: Int)? {
    let pattern =
      #"^\s*(?:_\s*=\s*)?(?:await\s+)?(?:try[!?]?\s+)?((?:self\.)?(?:[A-Za-z_][A-Za-z0-9_]*\.)*[A-Za-z_][A-Za-z0-9_]*)\s*(?:\(|\{)"#
    guard let match = firstMatch(pattern: pattern, in: line) else {
      return nil
    }

    let nsLine = line as NSString
    let headRange = match.range(at: 1)
    guard headRange.location != NSNotFound else { return nil }

    return (nsLine.substring(with: headRange), match.range.location)
  }

  private func shouldReportCall(head: String) -> Bool {
    let components = head.split(separator: ".").map(String.init)
    guard let first = components.first, let last = components.last else {
      return false
    }

    if head == "Task" {
      return true
    }

    if head.hasPrefix("DispatchQueue.") {
      return matchesSuspiciousVerb(last)
    }

    if head.hasPrefix("NotificationCenter.") && last == "post" {
      return true
    }

    if head.hasPrefix("UIApplication.") && last == "open" {
      return true
    }

    if first.first?.isUppercase == true {
      return false
    }

    return matchesSuspiciousVerb(last)
  }

  private func matchesSuspiciousVerb(_ name: String) -> Bool {
    for verb in Self.suspiciousVerbs {
      if name == verb {
        return true
      }

      guard name.hasPrefix(verb) else { continue }
      let boundaryIndex = name.index(name.startIndex, offsetBy: verb.count)
      guard boundaryIndex < name.endIndex else { continue }

      if name[boundaryIndex].isUppercase {
        return true
      }
    }

    return false
  }

  private func updatePendingBodyState(
    for line: String,
    pendingBody: inout PendingBody?
  ) {
    if var currentPendingBody = pendingBody {
      if lineContainsViewType(line) {
        currentPendingBody.hasViewType = true
      }

      if assignmentBeforeOpeningBrace(in: line) {
        pendingBody = nil
      } else {
        pendingBody = currentPendingBody
      }
    }

    guard pendingBody == nil,
          lineContainsBodyDeclarationStart(line) else {
      return
    }

    pendingBody = PendingBody(hasViewType: lineContainsViewType(line))
  }

  private func processBraces(
    in line: String,
    blockStack: inout [BlockKind],
    pendingBody: inout PendingBody?
  ) {
    var prefix = ""

    for character in line {
      switch character {
      case "{":
        if let currentPendingBody = pendingBody, currentPendingBody.hasViewType {
          blockStack.append(.body)
          pendingBody = nil
        } else if blockStack.contains(.body) {
          blockStack.append(shouldSuppressBlock(for: prefix) ? .suppressed : .regular)
        } else {
          blockStack.append(.other)
        }
      case "}":
        if !blockStack.isEmpty {
          _ = blockStack.popLast()
        }
      default:
        break
      }

      prefix.append(character)
    }
  }

  private func shouldSuppressBlock(for prefix: String) -> Bool {
    let trimmed = prefix.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return false }

    let modifierPattern =
      #"\.\s*(task|onAppear|onDisappear|onChange|onReceive|refreshable|onSubmit|onTapGesture|onLongPressGesture|simultaneousGesture|highPriorityGesture|gesture)\s*(\([^{}]*\))?\s*$"#
    if matches(pattern: modifierPattern, in: trimmed) {
      return true
    }

    let buttonPattern = #"\bButton\s*(\([^{}]*\))?\s*$"#
    if matches(pattern: buttonPattern, in: trimmed) {
      return true
    }

    let buttonActionPattern = #"\bButton\s*\([^{}]*action\s*:\s*$"#
    if matches(pattern: buttonActionPattern, in: trimmed) {
      return true
    }

    let closureLabelPattern = #"\b(action|perform)\s*:\s*$"#
    return matches(pattern: closureLabelPattern, in: trimmed)
  }

  private func lineContainsBodyDeclarationStart(_ line: String) -> Bool {
    matches(pattern: #"\bvar\s+body\b\s*:"#, in: line)
  }

  private func lineContainsViewType(_ line: String) -> Bool {
    line.contains("View")
  }

  private func assignmentBeforeOpeningBrace(in line: String) -> Bool {
    guard let assignmentIndex = line.firstIndex(of: "=") else {
      return false
    }

    guard let braceIndex = line.firstIndex(of: "{") else {
      return true
    }

    return assignmentIndex < braceIndex
  }

  private func sanitize(_ content: String) -> String {
    enum State {
      case code
      case lineComment
      case blockComment(depth: Int)
      case stringLiteral(escaped: Bool)
      case multilineStringLiteral
    }

    let characters = Array(content)
    var result: [Character] = []
    result.reserveCapacity(characters.count)

    var index = 0
    var state = State.code

    func matches(_ text: String, at index: Int) -> Bool {
      let candidates = Array(text)
      guard index + candidates.count <= characters.count else {
        return false
      }

      for offset in 0..<candidates.count where characters[index + offset] != candidates[offset] {
        return false
      }

      return true
    }

    while index < characters.count {
      let current = characters[index]

      switch state {
      case .code:
        if matches("//", at: index) {
          result.append(" ")
          result.append(" ")
          index += 2
          state = .lineComment
          continue
        }

        if matches("/*", at: index) {
          result.append(" ")
          result.append(" ")
          index += 2
          state = .blockComment(depth: 1)
          continue
        }

        if matches("\"\"\"", at: index) {
          result.append(" ")
          result.append(" ")
          result.append(" ")
          index += 3
          state = .multilineStringLiteral
          continue
        }

        if current == "\"" {
          result.append(" ")
          index += 1
          state = .stringLiteral(escaped: false)
          continue
        }

        result.append(current)
        index += 1

      case .lineComment:
        if current == "\n" {
          result.append("\n")
          index += 1
          state = .code
        } else {
          result.append(" ")
          index += 1
        }

      case .blockComment(let depth):
        if matches("/*", at: index) {
          result.append(" ")
          result.append(" ")
          index += 2
          state = .blockComment(depth: depth + 1)
          continue
        }

        if matches("*/", at: index) {
          result.append(" ")
          result.append(" ")
          index += 2
          let nextDepth = depth - 1
          state = nextDepth == 0 ? .code : .blockComment(depth: nextDepth)
          continue
        }

        result.append(current == "\n" ? "\n" : " ")
        index += 1

      case .stringLiteral(let escaped):
        if escaped {
          result.append(current == "\n" ? "\n" : " ")
          index += 1
          state = .stringLiteral(escaped: false)
          continue
        }

        if current == "\\" {
          result.append(" ")
          index += 1
          state = .stringLiteral(escaped: true)
          continue
        }

        if current == "\"" {
          result.append(" ")
          index += 1
          state = .code
          continue
        }

        result.append(current == "\n" ? "\n" : " ")
        index += 1

      case .multilineStringLiteral:
        if matches("\"\"\"", at: index) {
          result.append(" ")
          result.append(" ")
          result.append(" ")
          index += 3
          state = .code
          continue
        }

        result.append(current == "\n" ? "\n" : " ")
        index += 1
      }
    }

    return String(result)
  }

  private func firstMatch(
    pattern: String,
    in line: String
  ) -> NSTextCheckingResult? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return nil
    }

    let range = NSRange(line.startIndex..<line.endIndex, in: line)
    return regex.firstMatch(in: line, range: range)
  }

  private func matches(pattern: String, in line: String) -> Bool {
    firstMatch(pattern: pattern, in: line) != nil
  }

  private func column(fromUTF16Offset offset: Int, in line: String) -> Int {
    let utf16 = line.utf16
    let utf16Index = utf16.index(utf16.startIndex, offsetBy: offset)
    let stringIndex = String.Index(utf16Index, within: line) ?? line.startIndex
    return line.distance(from: line.startIndex, to: stringIndex) + 1
  }
}
