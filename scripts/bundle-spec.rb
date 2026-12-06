#!/usr/bin/env ruby
# api/openapi.yaml 의 외부 $ref(./examples/*.json)를 내용으로 펼쳐 한 파일짜리 명세를 만든다.
# Swift OpenAPI Generator가 외부 파일 참조를 지원하지 않아서 생성 전에 거친다.
#   ruby scripts/bundle-spec.rb <출력 경로>
require "yaml"
require "json"

spec_path = File.expand_path("../api/openapi.yaml", __dir__)
out = ARGV.fetch(0) { abort "사용법: ruby scripts/bundle-spec.rb <출력 경로>" }

def inline(node, base)
  case node
  when Hash
    ref = node["$ref"]
    if ref && !ref.start_with?("#")
      JSON.parse(File.read(File.expand_path(ref, base)))
    else
      node.each_with_object({}) { |(k, v), h| h[k] = inline(v, base) }
    end
  when Array then node.map { |v| inline(v, base) }
  else node
  end
end

bundled = inline(YAML.safe_load(File.read(spec_path)), File.dirname(spec_path))
File.write(out, YAML.dump(bundled))
