import Testing
@testable import SwintCore

struct AvoidSideEffectInBodyRuleTests {
  @Test
  func 바디내부에서직접호출하는코드가주어졌을때_린트를실행하면_경고를반환한다() {
    let source = """
    import SwiftUI

    final class ProfileViewModel: ObservableObject {
      @Published var name = ""

      func refresh() {}
    }

    struct ProfileView: View {
      @StateObject private var viewModel = ProfileViewModel()

      var body: some View {
        VStack {
          Text(viewModel.name)
          viewModel.refresh()
        }
      }
    }
    """

    let diagnostics = Linter().lint(
      filePath: "ProfileView.swift",
      content: source
    )

    #expect(diagnostics.count == 1)
    #expect(diagnostics.first?.ruleID == "avoid_side_effect_in_body")
    #expect(diagnostics.first?.line == 15)
  }

  @Test
  func 태스크와버튼액션콜백이주어졌을때_린트를실행하면_경고를반환하지않는다() {
    let source = """
    import SwiftUI

    final class ProfileViewModel: ObservableObject {
      @Published var name = ""

      func load() async {}
      func refresh() {}
    }

    struct ProfileView: View {
      @StateObject private var viewModel = ProfileViewModel()

      var body: some View {
        VStack {
          Text(viewModel.name)
        }
        .task {
          await viewModel.load()
        }
        .onAppear {
          viewModel.refresh()
        }

        Button("Reload") {
          viewModel.refresh()
        }
      }
    }
    """

    let diagnostics = Linter().lint(
      filePath: "ProfileView.swift",
      content: source
    )

    #expect(diagnostics.isEmpty)
  }

  @Test
  func 바디에서태스크생성과상태대입이주어졌을때_린트를실행하면_경고를반환한다() {
    let source = """
    import SwiftUI

    struct ProfileView: View {
      @State private var isPresented = false

      var body: some View {
        Task {
          print("load")
        }

        isPresented = true
        return Text("Profile")
      }
    }
    """

    let diagnostics = Linter().lint(
      filePath: "ProfileView.swift",
      content: source
    )

    #expect(diagnostics.count == 2)
    #expect(
      diagnostics.map(\.ruleID)
        == ["avoid_side_effect_in_body", "avoid_side_effect_in_body"]
    )
  }
}
