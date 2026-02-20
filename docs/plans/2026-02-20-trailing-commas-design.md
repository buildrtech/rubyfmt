# Trailing Commas in Multi-line Expressions

## Summary

Rubyfmt will enforce trailing commas on multi-line comma-separated expressions and strip them from single-line expressions (existing behavior). This applies to method call arguments, array literals, hash literals, and bare keyword-style hash args. It does not apply to method definition parameters (syntax error), block parameters (semantic meaning), `when` clauses, or binary ops.

## Behavior

- **Multi-line**: always add a trailing comma after the last item
- **Single-line**: strip trailing commas (existing behavior, unchanged)

### Examples

```ruby
# Single-line: no trailing comma (unchanged)
foo(a, b)
[1, 2, 3]
{a: 1, b: 2}

# Multi-line: trailing comma added
foo(
  a,
  b,
)

[
  1,
  2,
  3,
]

{
  a: 1,
  b: 2,
}

foo(
  bar: 1,
  baz: 2,
)
```

## Affected Constructs

| Construct | BreakableDelims | Trailing comma? |
|---|---|---|
| Method call args | `for_method_call()` | ✅ |
| Array literals | `for_array()` | ✅ |
| Hash literals | `for_hash()` | ✅ |
| Brace blocks | `for_brace_block()` | ❌ |
| Block params | `for_block_params()` | ❌ |
| Method def params | `for_method_def()` (new) | ❌ |
| `when` clauses | `for_when()` | ❌ |
| Binary ops | `for_binary_op()` | ❌ |
| Return/kw | `for_return_kw()` / `for_kw()` | ❌ |
| Parens | `for_parens()` | ❌ |

## Implementation: Strategy B (render-time injection)

Trailing commas are added during rendering rather than during AST formatting. This keeps the change surgical and centralized.

### Changes

1. **`delimiters.rs`**: Add a `trailing_comma: bool` field to `BreakableDelims`. Set `true` for `for_method_call()`, `for_array()`, and `for_hash()`. Set `false` for everything else. Add a new `for_method_def()` constructor identical to `for_method_call()` but with `trailing_comma: false`.

2. **`render_targets.rs`**: In `BreakableEntry::write_tokens`, when rendering `ConvertType::MultiLine` and `self.delims.trailing_comma` is true, emit a `ConcreteLineToken::Comma` before the closing delimiter.

3. **`format_prism.rs`**: Change method definition parameter formatting to use `BreakableDelims::for_method_def()` instead of `for_method_call()`.

4. **Test fixtures**: Update existing expected outputs for multi-line expressions to include trailing commas. Add new fixtures for trailing comma round-tripping.

### Edge Cases

- **Empty lists**: No items means no trailing comma. Only inject when there are tokens between delimiters.
- **Splat/double-splat last arg**: Trailing comma after `*args` or `**kwargs` is valid Ruby. No special handling needed.
- **Block arg last**: Rubyfmt renders block args outside the comma-separated list, so no conflict.
- **Input already has trailing comma**: Rubyfmt strips all trailing commas during formatting, so no double-comma risk at render time.
