// GFM tables whose lines end in whitespace.
//
// cmark-gfm (reading mode) accepts a table whose rows end in spaces or a tab;
// authors often leave two spaces on every line, a hard-line-break habit. Lezer's
// table grammar does not: its delimiter-row pattern (`| --- | --- |`) allows
// no whitespace after the final pipe, so such a table parses as a paragraph and
// the editor shows raw `| a | b |` text with no table grid or Row/Column menu.
//
// This wraps Lezer's own table parser rather than copying it, so it keeps
// following the library. Header and body rows already tolerate trailing
// whitespace; only the delimiter row, seen as the second line, is trimmed before
// the stock parser reads it. The delimiter's node then ends before the
// whitespace, and every other node is as before.
import { Table } from "@lezer/markdown"

const trailingWhitespace = /[ \t]+$/
const stock = Table.parseBlock[0]

export const trailingWhitespaceTable = {
  parseBlock: [{
    // Same name as the stock parser, so this replaces its `leaf` in place.
    name: "Table",
    leaf(cx, leaf) {
      const parser = stock.leaf(cx, leaf)
      if (!parser) return null
      const nextLine = parser.nextLine
      parser.nextLine = function (cx, line, leaf) {
        // `rows` is null until the second line (the delimiter row) is seen.
        if (this.rows !== null) return nextLine.call(this, cx, line, leaf)
        const text = line.text
        line.text = text.replace(trailingWhitespace, "")
        try {
          return nextLine.call(this, cx, line, leaf)
        } finally {
          line.text = text
        }
      }
      return parser
    },
    // Lets a table start on the line after paragraph text, as the stock rule
    // does, when its delimiter row ends in whitespace. This is added to the stock
    // rule, which still handles every other case, so it answers only that one.
    endLeaf(cx, line, leaf) {
      const next = cx.peekLine()
      if (!trailingWhitespace.test(next)) return false
      const trimmed = Object.create(cx)
      trimmed.peekLine = () => next.replace(trailingWhitespace, "")
      return stock.endLeaf(trimmed, line, leaf)
    },
  }],
}
