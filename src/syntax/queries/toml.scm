; TOML highlight query (later pattern wins on equal span)
; Table headers and bare keys
(bare_key) @type

(quoted_key) @string

(pair
  (bare_key) @property)

(pair
  (quoted_key) @property)

(pair
  (dotted_key
    (bare_key) @property))

(pair
  (dotted_key
    (quoted_key) @property))

; Literals
(boolean) @boolean

(comment) @comment

(string) @string

[
  (integer)
  (float)
] @number

[
  (offset_date_time)
  (local_date_time)
  (local_date)
  (local_time)
] @string.special

; Punctuation
[
  "."
  ","
] @punctuation.delimiter

"=" @operator

[
  "["
  "]"
  "[["
  "]]"
  "{"
  "}"
] @punctuation.bracket
