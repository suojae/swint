import Testing
@testable import SwintCore

struct AvoidForceUnwrapRuleTests {
  @Test
  func 강제언래핑코드가주어졌을때_린트를실행하면_경고를반환한다() {
    let source = """
    struct UserViewModel {
      let name: String!

      func title(user: User?) -> String {
        user!.name
      }
    }
    """

    let diagnostics = Linter().lint(
      filePath: "UserViewModel.swift",
      content: source
    )

    #expect(diagnostics.count == 2)
    #expect(diagnostics.map(\.ruleID) == ["avoid_force_unwrap", "avoid_force_unwrap"])
  }

  @Test
  func 주석과문자열그리고논리부정코드가주어졌을때_린트를실행하면_경고를반환하지않는다() {
    let source = #"""
    func validate(flag: Bool, name: String?) {
      if !flag {
        print("user!.name")
      }

      // name!
      /* name! */
      _ = name != nil
    }
    """#

    let diagnostics = Linter().lint(
      filePath: "Validation.swift",
      content: source
    )

    #expect(diagnostics.isEmpty)
  }
}
