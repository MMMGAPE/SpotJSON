import Foundation

for s in [
  #"{"id":999999999999999999999999,"d":0.0200,"url":"https://a","a":[false,null]}"#,
  "a=1&b=%E4%B8%AD&a=2", "<a><n>2</n></a>", "foo: bar\na: 2", "/* test */[1, 2]", #""{\"x\":1}""#,
] {
  let v = try convert(s)
  print(v.render())
  print(v.xml())
}
for s in ["[1,]", "{", "1 2", "01", "/*", "\"x"] { precondition((try? convert(s)) == nil) }
let t = try convert(#"{"arr":[{"x":2}]}"#).filter(".arr.map(x=>x.x)").render(0)
precondition(t == "[2]")

func checkIndent(_ key: IndentEdit.Key, _ before: String, _ expected: String) {
  let original = before as NSString
  let caret = original.range(of: "|")
  let source = original.replacingCharacters(in: caret, with: "") as NSString
  let change = IndentEdit.make(
    key, in: source, selection: NSRange(location: caret.location, length: 0))!
  let result = source.replacingCharacters(in: change.range, with: change.text) as NSString
  precondition(result.replacingCharacters(in: change.selection, with: "|") == expected)
}
checkIndent(
  .tab, "        ],\n|\n        \"answer\": 1", "        ],\n        |\n        \"answer\": 1")
checkIndent(
  .enter, "            \"speaker\": \"中文😀\"|\n          }",
  "            \"speaker\": \"中文😀\"\n            |\n          }")
checkIndent(.enter, "  \"items\": [|]", "  \"items\": [\n    |\n  ]")
checkIndent(.enter, "    {|", "    {\n      |")
checkIndent(.tab, "   |", "    |")
checkIndent(.backtab, "    |", "  |")
checkIndent(.enter, "  ],|\n  \"b\": 1", "  ],\n  |\n  \"b\": 1")
