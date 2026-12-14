import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/cognitive_complexity.dart';

const _max = 15;

void main() {
  group('cognitive complexity of a single function', () {
    test('plain sequential code scores zero', () {
      final report = analyzeSource(
        path: 'lib/plain.dart',
        content: '''
int add(int a, int b) {
  final sum = a + b;
  return sum;
}
''',
        maxComplexity: _max,
      );

      expect(report.functions, hasLength(1));
      expect(report.functions.single.name, 'add');
      expect(report.functions.single.complexity, 0);
      expect(report.violations, isEmpty);
    });

    test('single if scores one', () {
      final report = analyzeSource(
        path: 'lib/one_if.dart',
        content: '''
int f(int a) {
  if (a > 0) {
    return 1;
  }
  return 0;
}
''',
        maxComplexity: _max,
      );

      expect(report.functions.single.complexity, 1);
    });

    test('nested if scores incrementally more', () {
      final report = analyzeSource(
        path: 'lib/nested_if.dart',
        content: '''
int f(int a, int b) {
  if (a > 0) {
    if (b > 0) {
      return 1;
    }
  }
  return 0;
}
''',
        maxComplexity: _max,
      );

      // outer if = 1, nested if = 1 + nesting(1) = 2.
      expect(report.functions.single.complexity, 3);
    });

    test('else-if chains do not inflate nesting', () {
      final report = analyzeSource(
        path: 'lib/else_if.dart',
        content: '''
int f(int a) {
  if (a > 1) {
    return 1;
  } else if (a > 0) {
    return 2;
  } else {
    return 3;
  }
}
''',
        maxComplexity: _max,
      );

      // Two flat ifs plus one else.
      expect(report.functions.single.complexity, 3);
    });

    test('loops contribute and nest their bodies', () {
      final report = analyzeSource(
        path: 'lib/loops.dart',
        content: '''
int f(List<int> values) {
  var total = 0;
  for (final value in values) {
    if (value > 0) {
      total += value;
    }
  }
  return total;
}
''',
        maxComplexity: _max,
      );

      // for = 1, if inside loop = 1 + nesting(1) = 2.
      expect(report.functions.single.complexity, 3);
    });

    test('logical operator sequences score once per sequence', () {
      final report = analyzeSource(
        path: 'lib/logical.dart',
        content: '''
bool f(bool a, bool b, bool c) {
  return a && b || c;
}
''',
        maxComplexity: _max,
      );

      expect(report.functions.single.complexity, 1);
    });

    test('switch statements score once', () {
      final report = analyzeSource(
        path: 'lib/switch.dart',
        content: '''
int f(int a) {
  switch (a) {
    case 0:
      return 0;
    case 1:
      return 1;
    default:
      return 2;
  }
}
''',
        maxComplexity: _max,
      );

      expect(report.functions.single.complexity, 1);
    });

    test('try/catch adds a nested catch block', () {
      final report = analyzeSource(
        path: 'lib/try_catch.dart',
        content: '''
int f() {
  try {
    return 1;
  } on Exception {
    if (1 > 0) {
      return 2;
    }
    return 3;
  }
}
''',
        maxComplexity: _max,
      );

      // catch = 1, if inside catch = 1 + nesting(1) = 2.
      expect(report.functions.single.complexity, 3);
    });

    test('conditional expressions nest', () {
      final report = analyzeSource(
        path: 'lib/ternary.dart',
        content: '''
int f(int a) {
  return a > 0 ? 1 : 0;
}
''',
        maxComplexity: _max,
      );

      expect(report.functions.single.complexity, 1);
    });

    test('direct recursion adds one', () {
      final report = analyzeSource(
        path: 'lib/recursion.dart',
        content: '''
int factorial(int n) {
  if (n <= 1) {
    return 1;
  }
  return n * factorial(n - 1);
}
''',
        maxComplexity: _max,
      );

      // if = 1, recursion = 1.
      expect(report.functions.single.complexity, 2);
    });

    test('method declarations inside classes are measured', () {
      final report = analyzeSource(
        path: 'lib/klass.dart',
        content: '''
class Greeter {
  String greet(String name) {
    if (name.isEmpty) {
      return 'hello';
    }
    return name;
  }
}
''',
        maxComplexity: _max,
      );

      expect(report.functions, hasLength(1));
      expect(report.functions.single.name, 'greet');
      expect(report.functions.single.complexity, 1);
    });

    test('reports a violation when a function exceeds the maximum', () {
      final report = analyzeSource(
        path: 'lib/toocomplex.dart',
        content: '''
int f(int a) {
  if (a > 0) {
    if (a > 1) {
      if (a > 2) {
        if (a > 3) {
          if (a > 4) {
            return 5;
          }
        }
      }
    }
  }
  return 0;
}
''',
        maxComplexity: _max,
      );

      // 1 + 2 + 3 + 4 + 5 = 15 which is allowed; one more level would fail.
      expect(report.functions.single.complexity, 15);
      expect(report.violations, isEmpty);

      final overMax = analyzeSource(
        path: 'lib/toocomplex.dart',
        content: '''
int f(int a) {
  if (a > 0) {
    if (a > 1) {
      if (a > 2) {
        if (a > 3) {
          if (a > 4) {
            if (a > 5) {
              return 6;
            }
          }
        }
      }
    }
  }
  return 0;
}
''',
        maxComplexity: _max,
      );

      expect(overMax.functions.single.complexity, 21);
      expect(overMax.violations, hasLength(1));
      expect(overMax.violations.single.functionName, 'f');
      expect(overMax.violations.single.maxComplexity, _max);
    });
  });

  group('closures, constructors and switch expressions', () {
    const deepNestInClosure = '''
int f(List<int> values) {
  values.forEach((value) {
    if (value > 0) {
      if (value > 1) {
        if (value > 2) {
          if (value > 3) {
            if (value > 4) {
              return;
            }
          }
        }
      }
    }
  });
  return 0;
}
''';

    test('anonymous closures are measured as their own unit', () {
      final report = analyzeSource(
        path: 'lib/closure.dart',
        content: deepNestInClosure,
        maxComplexity: _max,
      );

      expect(report.functions, hasLength(2));
      // The closure body is not charged to the enclosing function.
      expect(report.functions.first.name, 'f');
      expect(report.functions.first.complexity, 0);
      expect(report.functions.last.name, '<closure>');
      expect(report.functions.last.complexity, 15);
      expect(report.violations, isEmpty);
    });

    test('closures exceeding the threshold are reported', () {
      final report = analyzeSource(
        path: 'lib/closure.dart',
        content: deepNestInClosure,
        maxComplexity: 10,
      );

      expect(report.violations, hasLength(1));
      expect(report.violations.single.functionName, '<closure>');
      expect(report.violations.single.complexity, 15);
      expect(report.violations.single.line, 2);
    });

    test('closures nested in closures are measured separately', () {
      final report = analyzeSource(
        path: 'lib/nested_closure.dart',
        content: '''
void outer() {
  final inner = () {
    if (1 > 0) {
      if (2 > 0) {
        return;
      }
    }
  };
  inner();
}
''',
        maxComplexity: _max,
      );

      expect(report.functions, hasLength(2));
      expect(report.functions.first.name, 'outer');
      expect(report.functions.first.complexity, 0);
      expect(report.functions.last.name, '<closure>');
      expect(report.functions.last.complexity, 3);
    });

    test('constructor bodies are measured', () {
      final report = analyzeSource(
        path: 'lib/config.dart',
        content: '''
class Config {
  Config(int seed) {
    if (seed > 0) {
      if (seed > 1) {
        if (seed > 2) {
          if (seed > 3) {
            if (seed > 4) {
              value = seed;
            }
          }
        }
      }
    }
  }

  int value = 0;
}
''',
        maxComplexity: _max,
      );

      expect(report.functions, hasLength(1));
      expect(report.functions.single.name, 'Config');
      expect(report.functions.single.complexity, 15);
    });

    test('named constructors keep their class-qualified name', () {
      final report = analyzeSource(
        path: 'lib/config.dart',
        content: '''
class Config {
  Config.fromSeed(int seed) : value = seed;

  final int value;
}
''',
        maxComplexity: _max,
      );

      expect(report.functions, hasLength(1));
      expect(report.functions.single.name, 'Config.fromSeed');
      expect(report.functions.single.complexity, 0);
    });

    test('switch expressions score and nest', () {
      final simple = analyzeSource(
        path: 'lib/switch_expression.dart',
        content: '''
int f(int a) => switch (a) {
  0 => 1,
  _ => 2,
};
''',
        maxComplexity: _max,
      );

      expect(simple.functions.single.complexity, 1);

      final nested = analyzeSource(
        path: 'lib/switch_expression.dart',
        content: '''
int f(int a) {
  return switch (a) {
    0 => 1,
    _ => a > 0 ? 2 : 3,
  };
}
''',
        maxComplexity: _max,
      );

      // switch expression = 1, ternary inside a case at nesting 1 = 1 + 1.
      expect(nested.functions.single.complexity, 3);
    });
  });
}
