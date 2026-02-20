# Trailing Commas Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Enforce trailing commas on multi-line comma-separated expressions (method calls, arrays, hashes) while preserving the existing behavior of stripping them from single-line expressions.

**Architecture:** Add a `trailing_comma` flag to `BreakableDelims`. During multi-line rendering in `BreakableEntry::write_tokens`, inject a `Comma` token before the closing delimiter when the flag is set and the entry has content. Introduce a new `for_method_def()` delimiter to distinguish method definitions (where trailing commas are a syntax error) from method calls. Add a fixture regeneration script to minimize merge conflicts when pulling upstream changes.

**Tech Stack:** Rust, ruby-prism parser, rubyfmt internals

**Fork maintenance note:** This project is a fork of rubyfmt. The code changes (3 files) are small and isolated. Test fixture updates should NOT be maintained by hand — use `script/update_fixtures.sh` to regenerate expected files after any upstream merge.

---

### Task 1: Add `trailing_comma` field to `BreakableDelims`

**Files:**
- Modify: `librubyfmt/src/delimiters.rs`

**Step 1: Add the field and update constructors**

In `BreakableDelims`, add a `trailing_comma: bool` field and set it appropriately in each constructor:

```rust
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BreakableDelims {
    single_line: DelimiterPair,
    multi_line: DelimiterPair,
    trailing_comma: bool,
}

impl BreakableDelims {
    pub fn for_method_call() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new("(", ")"),
            multi_line: DelimiterPair::new("(", ")"),
            trailing_comma: true,
        }
    }

    pub fn for_method_def() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new("(", ")"),
            multi_line: DelimiterPair::new("(", ")"),
            trailing_comma: false,
        }
    }

    pub fn for_return_kw() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new(" ", ""),
            multi_line: DelimiterPair::new(" [", "]"),
            trailing_comma: false,
        }
    }

    pub fn for_kw() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new(" ", ""),
            multi_line: DelimiterPair::new("(", ")"),
            trailing_comma: false,
        }
    }

    pub fn for_block_params() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new(" |", "|"),
            multi_line: DelimiterPair::new(" |", "|"),
            trailing_comma: false,
        }
    }

    pub fn for_array() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new("[", "]"),
            multi_line: DelimiterPair::new("[", "]"),
            trailing_comma: true,
        }
    }

    pub fn for_when() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new(" ", ""),
            multi_line: DelimiterPair::new("", ""),
            trailing_comma: false,
        }
    }

    pub fn for_hash() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new("{", "}"),
            multi_line: DelimiterPair::new("{", "}"),
            trailing_comma: true,
        }
    }

    pub fn for_brace_block() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new("{", " }"),
            multi_line: DelimiterPair::new("{", "}"),
            trailing_comma: false,
        }
    }

    pub fn for_binary_op() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new("", ""),
            multi_line: DelimiterPair::new("", ""),
            trailing_comma: false,
        }
    }

    pub fn for_parens() -> Self {
        BreakableDelims {
            single_line: DelimiterPair::new("(", ")"),
            multi_line: DelimiterPair::new("(", ")"),
            trailing_comma: false,
        }
    }
    // ... existing accessor methods unchanged ...

    pub fn has_trailing_comma(&self) -> bool {
        self.trailing_comma
    }
}
```

**Step 2: Verify it compiles**

Run: `cargo build 2>&1 | head -20`
Expected: Successful build (no new errors — the field is added but not yet consumed)

**Step 3: Commit**

```bash
git add librubyfmt/src/delimiters.rs
git commit -m "Add trailing_comma field to BreakableDelims"
```

---

### Task 2: Use `for_method_def()` for method definition parameters

**Files:**
- Modify: `librubyfmt/src/format_prism.rs:1389`

**Step 1: Change the delimiter type for def nodes**

In `format_def_body`, change the `breakable_of` call from `BreakableDelims::for_method_call()` to `BreakableDelims::for_method_def()`:

```rust
// In format_def_body, around line 1389
ps.breakable_of(
    BreakableDelims::for_method_def(),
    |ps| {
```

**Step 2: Search for any other method def parameter formatting that uses `for_method_call()`**

Run: `rg -n "for_method_call" librubyfmt/src/format_prism.rs` and check each usage to see if any are for method definitions vs calls. The usages at lines 1862, 1864, 1989, 2081, 3464, 3618, 4231, 4867 should all be inspected.

Note: Line 1389 is the only one inside `format_def_body`. The others are for actual call nodes (CallNode, super, yield, etc.) and should remain `for_method_call()`.

**Step 3: Verify it compiles**

Run: `cargo build 2>&1 | head -20`
Expected: Successful build

**Step 4: Commit**

```bash
git add librubyfmt/src/format_prism.rs
git commit -m "Use for_method_def() delimiters for method definition parameters"
```

---

### Task 3: Inject trailing comma during multi-line rendering

**Files:**
- Modify: `librubyfmt/src/render_targets.rs` (the `write_tokens` method on `BreakableEntry`)

**Step 1: Add trailing comma injection in `write_tokens`**

In `BreakableEntry`'s `write_tokens` method, for the `ConvertType::MultiLine` branch, inject a `Comma` token before the closing delimiter — but only when `self.delims.has_trailing_comma()` is true and the entry has content tokens (not just collapsing newlines and indents):

```rust
fn write_tokens(self, ct: ConvertType, out: &mut Vec<ConcreteLineTokenAndTargets<'src>>) {
    match ct {
        ConvertType::MultiLine => {
            out.push(self.delims.multi_line_open().into());
            for t in self.tokens {
                t.write_multi_line(out);
            }
            if self.delims.has_trailing_comma() {
                // Insert a trailing comma before the closing delimiter.
                // Walk backwards from the end to find the right insertion point:
                // skip over HardNewLine and Indent tokens to place the comma
                // after the last content token.
                let mut insert_pos = out.len();
                while insert_pos > 0 {
                    match &out[insert_pos - 1] {
                        ConcreteLineTokenAndTargets::ConcreteLineToken(
                            ConcreteLineToken::HardNewLine
                            | ConcreteLineToken::Indent { .. }
                        ) => {
                            insert_pos -= 1;
                        }
                        _ => break,
                    }
                }
                // Only insert if there's actual content (not just newlines/indents/delims)
                if insert_pos > 1 {
                    let prev = &out[insert_pos - 1];
                    let is_content = !matches!(
                        prev,
                        ConcreteLineTokenAndTargets::ConcreteLineToken(
                            ConcreteLineToken::Delim { .. }
                            | ConcreteLineToken::Comment { .. }
                        )
                    );
                    if is_content {
                        out.insert(
                            insert_pos,
                            ConcreteLineTokenAndTargets::ConcreteLineToken(
                                ConcreteLineToken::Comma,
                            ),
                        );
                    }
                }
            }
            out.push(self.delims.multi_line_close().into());
        }
        ConvertType::SingleLine => {
            out.push(self.delims.single_line_open().into());
            for t in self.tokens {
                t.write_single_line(out);
            }
            out.push(self.delims.single_line_close().into());
        }
    }
}
```

**Step 2: Verify it compiles**

Run: `cargo build 2>&1 | head -20`
Expected: Successful build

**Step 3: Run a quick smoke test**

Run: `echo 'foo(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z)' | cargo run --`
Expected: Output should show a multi-line method call with trailing comma on the last arg.

Run: `echo 'foo(a, b)' | cargo run --`
Expected: `foo(a, b)` — no trailing comma on single-line.

Run: `echo '[]' | cargo run --`
Expected: `[]` — empty array unchanged.

**Step 4: Commit**

```bash
git add librubyfmt/src/render_targets.rs
git commit -m "Inject trailing comma in multi-line breakable entries"
```

---

### Task 4: Add fixture regeneration script

**Files:**
- Create: `script/update_fixtures.sh`

**Step 1: Create the script**

```bash
#!/usr/bin/env bash
set -euo pipefail

# Regenerate all _expected.rb fixture files by running rubyfmt on _actual.rb files.
# Use this after pulling upstream changes or after modifying formatting behavior.

cd "$(git rev-parse --show-toplevel)"

cargo build

binary="./target/debug/rubyfmt-main"
updated=0
failed=0

for actual in fixtures/small/*_actual.rb fixtures/large/*_actual.rb; do
  expected="${actual/_actual.rb/_expected.rb}"
  if [ ! -f "$expected" ]; then
    continue
  fi

  if output=$("$binary" "$actual" 2>/dev/null); then
    echo "$output" > "$expected"
    ((updated++))
  else
    echo "FAILED: $actual"
    ((failed++))
  fi
done

echo ""
echo "Updated $updated fixture(s)."
if [ "$failed" -gt 0 ]; then
  echo "Failed to process $failed fixture(s)."
  exit 1
fi

# Verify idempotency
echo ""
echo "Verifying idempotency..."
not_idempotent=0
for expected in fixtures/small/*_expected.rb fixtures/large/*_expected.rb; do
  if idempotent_output=$("$binary" "$expected" 2>/dev/null); then
    if ! diff -q <(echo "$idempotent_output") "$expected" > /dev/null 2>&1; then
      echo "NOT IDEMPOTENT: $expected"
      diff <(echo "$idempotent_output") "$expected" || true
      ((not_idempotent++))
    fi
  fi
done

if [ "$not_idempotent" -gt 0 ]; then
  echo "$not_idempotent fixture(s) are not idempotent!"
  exit 1
else
  echo "All fixtures are idempotent."
fi
```

**Step 2: Make it executable**

Run: `chmod +x script/update_fixtures.sh`

**Step 3: Commit**

```bash
git add script/update_fixtures.sh
git commit -m "Add fixture regeneration script for fork maintenance"
```

---

### Task 5: Update existing test fixtures

**Files:**
- Modify: All `fixtures/**/*_expected.rb` files affected by trailing comma changes

**Step 1: Run the fixture regeneration script**

Run: `./script/update_fixtures.sh`
Expected: All fixtures updated and idempotent.

**Step 2: Run the full test suite**

Run: `cargo test 2>&1 | tail -20`
Expected: All tests pass.

**Step 3: Review the diffs to sanity-check the changes**

Run: `git diff fixtures/ | head -200`

Verify that the changes are all trailing comma additions in multi-line expressions, and that no single-line expressions or method definitions have gained trailing commas.

**Step 4: Commit**

```bash
git add fixtures/
git commit -m "Update test fixtures for trailing comma enforcement"
```

---

### Task 6: Add new test fixtures for trailing comma behavior

**Files:**
- Create: `fixtures/small/trailing_comma_multiline_array_actual.rb`
- Create: `fixtures/small/trailing_comma_multiline_array_expected.rb`
- Create: `fixtures/small/trailing_comma_multiline_hash_actual.rb`
- Create: `fixtures/small/trailing_comma_multiline_hash_expected.rb`
- Create: `fixtures/small/trailing_comma_multiline_call_actual.rb`
- Create: `fixtures/small/trailing_comma_multiline_call_expected.rb`
- Create: `fixtures/small/trailing_comma_single_line_actual.rb`
- Create: `fixtures/small/trailing_comma_single_line_expected.rb`

**Step 1: Create multi-line array fixture**

`trailing_comma_multiline_array_actual.rb`:
```ruby
x = [
  1,
  2,
  3
]

y = [
  1,
  2,
  3,
]

z = [
  *a,
  **b
]
```

`trailing_comma_multiline_array_expected.rb`:
```ruby
x = [
  1,
  2,
  3,
]

y = [
  1,
  2,
  3,
]

z = [
  *a,
  **b,
]
```

**Step 2: Create multi-line hash fixture**

`trailing_comma_multiline_hash_actual.rb`:
```ruby
x = {
  a: 1,
  b: 2,
  c: 3
}

y = {
  a: 1,
  b: 2,
  c: 3,
}
```

`trailing_comma_multiline_hash_expected.rb`:
```ruby
x = {
  a: 1,
  b: 2,
  c: 3,
}

y = {
  a: 1,
  b: 2,
  c: 3,
}
```

**Step 3: Create multi-line method call fixture**

`trailing_comma_multiline_call_actual.rb`:
```ruby
foo(a_long_variable_name, another_long_variable_name, yet_another_long_variable_name, and_still_one_more_long_variable)

foo(
  a,
  b,
  c
)

bar(
  x: 1,
  y: 2
)
```

`trailing_comma_multiline_call_expected.rb`:
Run rubyfmt on the actual file to generate the expected output. Should show trailing commas on all multi-line calls.

**Step 4: Create single-line fixture (trailing commas stripped)**

`trailing_comma_single_line_actual.rb`:
```ruby
foo(a, b,)
[1, 2, 3,]
{a: 1, b: 2,}
```

`trailing_comma_single_line_expected.rb`:
```ruby
foo(a, b)
[1, 2, 3]
{a: 1, b: 2}
```

**Step 5: Run the new tests**

Run: `cargo test trailing_comma 2>&1`
Expected: All new trailing comma tests pass.

**Step 6: Run the full test suite**

Run: `cargo test 2>&1 | tail -20`
Expected: All tests pass.

**Step 7: Commit**

```bash
git add fixtures/small/trailing_comma_*
git commit -m "Add test fixtures for trailing comma enforcement"
```

---

### Task 7: Edge case validation

**Step 1: Verify method definitions do NOT get trailing commas**

Run:
```bash
echo 'def foo(a_long_param, another_long_param, yet_another_long_param, still_another_long_param, one_more_param)
  puts a_long_param
end' | cargo run --
```
Expected: Multi-line method def with NO trailing comma after the last parameter.

**Step 2: Verify block params do NOT get trailing commas**

Run:
```bash
echo '[1, 2, 3].each do |a_long_param, another_long_param, yet_another_long_param, still_another_long_param|
  puts a_long_param
end' | cargo run --
```
Expected: No trailing comma in block params.

**Step 3: Verify empty containers are unchanged**

Run:
```bash
echo '[]
{}
foo()' | cargo run --
```
Expected: All three unchanged, no trailing commas.

**Step 4: Verify arrays/hashes with only comments don't get trailing commas**

Run:
```bash
echo '[
  # just a comment
]' | cargo run --
```
Expected: No trailing comma added.

**Step 5: Run the full test suite one final time**

Run: `cargo test 2>&1 | tail -20`
Expected: All tests pass.

**Step 6: Commit any fixes if needed**

```bash
git add -A
git commit -m "Edge case fixes for trailing comma enforcement"
```
