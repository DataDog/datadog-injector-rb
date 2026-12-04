target :types do
  signature 'sig/types'
  signature 'sig/imports'
  library 'pathname'
end

target :injector do
  unreferenced!
  implicitly_returns_nil!
  configure_code_diagnostics(Steep::Diagnostic::Ruby.strict) do |diagnostics|
    diagnostics[Steep::Diagnostic::Ruby::MethodDefinitionMissing] = :error
    diagnostics[Steep::Diagnostic::Ruby::SyntaxError] = :error
    diagnostics[Steep::Diagnostic::Ruby::UnexpectedError] = :error
  end
  check 'src/mod/injector.rb'
  signature 'sig/injector'
  library 'pathname'
end

target :context do
  unreferenced!
  implicitly_returns_nil!
  configure_code_diagnostics(Steep::Diagnostic::Ruby.strict) do |diagnostics|
    diagnostics[Steep::Diagnostic::Ruby::MethodDefinitionMissing] = :error
    diagnostics[Steep::Diagnostic::Ruby::SyntaxError] = :error
    diagnostics[Steep::Diagnostic::Ruby::UnexpectedError] = :error
  end
  check 'src/mod/context.rb'
  signature 'sig/context'
end

target :report do
  unreferenced!
  implicitly_returns_nil!
  configure_code_diagnostics(Steep::Diagnostic::Ruby.strict) do |diagnostics|
    diagnostics[Steep::Diagnostic::Ruby::MethodDefinitionMissing] = :error
    diagnostics[Steep::Diagnostic::Ruby::SyntaxError] = :error
    diagnostics[Steep::Diagnostic::Ruby::UnexpectedError] = :error
  end
  check 'src/mod/report.rb'
  check 'tools/typing/contracts.rb'
  signature 'sig/report'
end
