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
