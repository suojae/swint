public enum DefaultRuleSet {
  public static let rules: [any Rule] = [
    AvoidForceUnwrapRule(),
    AvoidSideEffectInBodyRule(),
  ]
}
