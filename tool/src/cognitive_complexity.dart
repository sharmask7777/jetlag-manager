import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Complexity measurement for one function or method.
class FunctionComplexity {
  /// Creates a measurement for [name] in [path] starting at [line].
  const new({required this.path, required this.name, required this.line, required this.complexity});

  /// File that declares the function.
  final String path;

  /// Function or method name.
  final String name;

  /// 1-based line of the function declaration.
  final int line;

  /// Cognitive complexity score.
  final int complexity;
}

/// A function whose complexity exceeds the configured maximum.
class ComplexityViolation {
  /// Creates a violation record.
  const new({
    required this.path,
    required this.functionName,
    required this.line,
    required this.complexity,
    required this.maxComplexity,
  });

  /// File that declares the function.
  final String path;

  /// Function or method name.
  final String functionName;

  /// 1-based line of the function declaration.
  final int line;

  /// Measured cognitive complexity.
  final int complexity;

  /// Threshold the function had to stay within.
  final int maxComplexity;
}

/// Result of measuring every function in one source file.
class ComplexityReport {
  /// Creates a report from measured [functions] and derived [violations].
  const new({required this.functions, required this.violations});

  /// Every measured function, in source order.
  final List<FunctionComplexity> functions;

  /// Functions that exceeded their threshold.
  final List<ComplexityViolation> violations;
}

/// Measures cognitive complexity (Sonar-style nesting increments) per function.
///
/// Rules implemented:
/// - +1, plus the current nesting level, for `if`, `for`, `for-in`, `while`,
///   `do-while`, `switch`, `catch`, and conditional expressions.
/// - +1 for each `else`, +1 for each maximal sequence of `&&`/`||`, +1 for a
///   labelled `break`/`continue`, +1 for direct recursion.
/// - `else if` chains stay at the same nesting level, as Sonar defines.
/// - Nested function declarations/bodies are measured separately and do not
///   inflate the enclosing function.
ComplexityReport analyzeSource({
  required String path,
  required String content,
  required int maxComplexity,
}) {
  final unit = parseString(content: content, throwIfDiagnostics: false).unit;
  final collector = _FunctionCollector();
  unit.accept(collector);

  final functions = <FunctionComplexity>[];
  final violations = <ComplexityViolation>[];
  for (final declaration in collector.declarations) {
    final complexity = _scoreFunction(declaration);
    final line = unit.lineInfo.getLocation(declaration.offset).lineNumber;
    functions.add(
      FunctionComplexity(path: path, name: declaration.name, line: line, complexity: complexity),
    );
    if (complexity > maxComplexity) {
      violations.add(
        ComplexityViolation(
          path: path,
          functionName: declaration.name,
          line: line,
          complexity: complexity,
          maxComplexity: maxComplexity,
        ),
      );
    }
  }

  return ComplexityReport(functions: functions, violations: violations);
}

int _scoreFunction(_FunctionDeclaration declaration) {
  final visitor = _ComplexityVisitor();
  declaration.body.accept(visitor);
  final recursionBonus = _isRecursive(declaration) ? 1 : 0;
  return visitor.score + recursionBonus;
}

bool _isRecursive(_FunctionDeclaration declaration) {
  final finder = _SelfCallVisitor(declaration.name);
  declaration.body.accept(finder);
  return finder.found;
}

class _FunctionDeclaration {
  new({required this.name, required this.body, required this.offset});

  final String name;
  final AstNode body;
  final int offset;
}

class _FunctionCollector extends RecursiveAstVisitor<void> {
  final List<_FunctionDeclaration> declarations = [];

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    declarations.add(
      _FunctionDeclaration(
        name: node.name.lexeme,
        body: node.functionExpression.body,
        offset: node.offset,
      ),
    );
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    declarations.add(
      _FunctionDeclaration(name: node.name.lexeme, body: node.body, offset: node.offset),
    );
    super.visitMethodDeclaration(node);
  }
}

class _ComplexityVisitor extends RecursiveAstVisitor<void> {
  int score = 0;
  int _nesting = 0;

  void _bump() => score += 1 + _nesting;

  void _visitNested(AstNode node) {
    _bump();
    _nesting++;
    node.accept(this);
    _nesting--;
  }

  @override
  void visitIfStatement(IfStatement node) {
    _bump();
    _nesting++;
    node.thenStatement.accept(this);
    _nesting--;

    final elseStatement = node.elseStatement;
    if (elseStatement == null) {
      return;
    }
    if (elseStatement is IfStatement) {
      // `else if` continues the same chain instead of deepening it.
      elseStatement.accept(this);
      return;
    }
    score++;
    _nesting++;
    elseStatement.accept(this);
    _nesting--;
  }

  @override
  void visitForStatement(ForStatement node) {
    _bump();
    _nesting++;
    node.forLoopParts.accept(this);
    node.body.accept(this);
    _nesting--;
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    _bump();
    _nesting++;
    node.condition.accept(this);
    node.body.accept(this);
    _nesting--;
  }

  @override
  void visitDoStatement(DoStatement node) {
    _bump();
    _nesting++;
    node.body.accept(this);
    node.condition.accept(this);
    _nesting--;
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    _bump();
    _nesting++;
    node.expression.accept(this);
    for (final member in node.members) {
      member.accept(this);
    }
    _nesting--;
  }

  @override
  void visitCatchClause(CatchClause node) {
    _visitNested(node.body);
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    _bump();
    _nesting++;
    node.condition.accept(this);
    node.thenExpression.accept(this);
    node.elseExpression.accept(this);
    _nesting--;
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    if (!_isLogical(node)) {
      super.visitBinaryExpression(node);
      return;
    }
    final parent = node.parent;
    final insideSequence = parent is BinaryExpression && _isLogical(parent);
    // Each maximal chain counts once; a parenthesised sub-chain is its own chain.
    if (!insideSequence || parent is ParenthesizedExpression) {
      score++;
    }
    node.leftOperand.accept(this);
    node.rightOperand.accept(this);
  }

  @override
  void visitBreakStatement(BreakStatement node) {
    if (node.label != null) {
      score++;
    }
    super.visitBreakStatement(node);
  }

  @override
  void visitContinueStatement(ContinueStatement node) {
    if (node.label != null) {
      score++;
    }
    super.visitContinueStatement(node);
  }

  // Nested functions are measured as their own entry, not this function's cost.
  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {}

  @override
  void visitMethodDeclaration(MethodDeclaration node) {}

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

bool _isLogical(BinaryExpression node) =>
    node.operator.type == TokenType.AMPERSAND_AMPERSAND || node.operator.type == TokenType.BAR_BAR;

class _SelfCallVisitor extends RecursiveAstVisitor<void> {
  new(this.name);

  final String name;
  bool found = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    if (node.methodName.name == name && (target == null || target is ThisExpression)) {
      found = true;
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    final function = node.function;
    if (function is SimpleIdentifier && function.name == name) {
      found = true;
    }
    super.visitFunctionExpressionInvocation(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.name.lexeme != name) {
      super.visitFunctionDeclaration(node);
    }
  }
}
