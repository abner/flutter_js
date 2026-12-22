import sys

EXPRESSIONS = [
    "X", "f(X)", "o.m(X)", "({ m: X })", "[X]", "[1, ...X]", "f(...X)", "1 + (X)", "(X) + 1", "a === (X)",
    "!(X)", "typeof (X)", "(X) ? 1 : 2", "c ? X : 2", "(X) || 1", "c && (X)", "r = X", "r += X", "o.p = X",
    "o[X] = 1", "[r] = X", "({ r } = X)", "`${X}`", "new F(X)", "(X).p", "(X)()", "void (X)", "r = f(X)",
    "(X, 1)", "(1, X)", "yield* X", "r = yield* X", "f(yield* X)",
]
STATEMENTS = [
    "E;", "const v = E;", "let w = E;", "var { p } = E;", "return E;", "if (E) {}", "while (E) { break; }",
    "do {} while (E);", "for (E;;) { break; }", "for (; E;) { break; }", "for (const k in E) {}",
    "for (const k of E) {}", "for (const k of [1]) { E; }", "switch (E) {}", "throw E;",
]
WRAPPERS = [
    "S",
    "try { S } finally { a = 1; }",
    "try { S } catch (e) { a = 2; } finally { a = 1; }",
    "try { a = 0; } catch (e) { S } finally { a = 1; }",
    "try { S } catch (e) { a = 2; }",
    "try { a = 0; } finally { S }",
    "try { for (;;) { S break; } } finally { a = 1; }",
    "try { const h = function* () { S }; } finally { a = 1; }",
]

with open(sys.argv[1], "w", newline="\n", encoding="utf-8") as out:
    for wrapper in WRAPPERS:
        for stmt in STATEMENTS:
            for expr in EXPRESSIONS:
                body = wrapper.replace("S", stmt.replace("E", expr.replace("X", "yield g()")))
                out.write("function* t(c, o, F) { let r, a; " + body + " }\n")
