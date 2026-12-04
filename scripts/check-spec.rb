#!/usr/bin/env ruby
# api/openapi.yaml 을 설치 없이(macOS 기본 Ruby) 검사한다.
#   ruby scripts/check-spec.rb
# 1) 모든 $ref 가 실제로 있는 곳을 가리키는지
# 2) 예시(api/examples/*.json)가 가리키는 스키마에 맞는지 (type, required, enum, pattern,
#    uuid·date-time·date·uri 형식, minItems·maxItems, minimum·maximum, const, allOf)
# CI에서는 이와 별도로 Redocly 린터도 돌린다.
require "yaml"
require "json"
require "date"

ROOT = File.expand_path("..", __dir__)
SPEC_PATH = File.join(ROOT, "api/openapi.yaml")
SPEC = YAML.safe_load(File.read(SPEC_PATH))
$errors = []

# macOS 기본 Ruby(2.6)에서도 돌도록 옛 문법만 쓴다.
def fail!(msg)
  $errors << msg
end

def resolve_internal(ref)
  ref.sub(%r{\A#/}, "").split("/").reduce(SPEC) { |node, key| node.is_a?(Hash) ? node[key] : nil }
end

# 1) $ref 검사 (내부 #/... 와 외부 ./examples/... 파일)
def walk_refs(node, path)
  case node
  when Hash
    if (ref = node["$ref"])
      if ref.start_with?("#/")
        fail!("#{path}: 없는 곳을 가리켜요 → #{ref}") if resolve_internal(ref).nil?
      else
        file = File.expand_path(ref, File.dirname(SPEC_PATH))
        fail!("#{path}: 파일이 없어요 → #{ref}") unless File.exist?(file)
      end
    end
    node.each { |k, v| walk_refs(v, "#{path}/#{k}") }
  when Array
    node.each_with_index { |v, i| walk_refs(v, "#{path}[#{i}]") }
  end
end
walk_refs(SPEC, "")

# 2) 예시를 스키마로 검사
UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
def validate(value, schema, path)
  schema = resolve_internal(schema["$ref"]) if schema["$ref"]
  (schema["allOf"] || []).each { |s| validate(value, s, path) }
  fail!("#{path}: #{value.inspect} 는 #{schema['const'].inspect} 이어야 해요") if schema.key?("const") && value != schema["const"]
  fail!("#{path}: #{value.inspect} 는 #{schema['enum']} 중 하나여야 해요") if schema["enum"] && !schema["enum"].include?(value)

  case schema["type"]
  when "object"
    return fail!("#{path}: 객체여야 해요") unless value.is_a?(Hash)
    (schema["required"] || []).each { |k| fail!("#{path}: 필수 키 '#{k}' 가 없어요") unless value.key?(k) }
    props = schema["properties"] || {}
    value.each do |k, v|
      if props[k] then validate(v, props[k], "#{path}.#{k}")
      elsif schema["additionalProperties"] != true && !schema["allOf"]
        fail!("#{path}: 명세에 없는 키 '#{k}'")
      end
    end
  when "array"
    return fail!("#{path}: 배열이어야 해요") unless value.is_a?(Array)
    fail!("#{path}: 최소 #{schema['minItems']}개") if schema["minItems"] && value.size < schema["minItems"]
    fail!("#{path}: 최대 #{schema['maxItems']}개") if schema["maxItems"] && value.size > schema["maxItems"]
    value.each_with_index { |v, i| validate(v, schema["items"], "#{path}[#{i}]") } if schema["items"]
  when "string"
    return fail!("#{path}: 문자열이어야 해요") unless value.is_a?(String)
    fail!("#{path}: 형식 #{schema['pattern']} 과 달라요") if schema["pattern"] && value !~ Regexp.new(schema["pattern"])
    case schema["format"]
    when "uuid" then fail!("#{path}: UUID가 아니에요") unless value =~ UUID
    when "date-time" then (DateTime.iso8601(value) rescue fail!("#{path}: ISO 8601 시각이 아니에요"))
    when "date" then (Date.iso8601(value) rescue fail!("#{path}: 날짜가 아니에요"))
    when "uri" then fail!("#{path}: URI가 아니에요") unless value =~ %r{\Ahttps?://}
    end
  when "integer", "number"
    ok = schema["type"] == "integer" ? value.is_a?(Integer) : value.is_a?(Numeric)
    return fail!("#{path}: #{schema['type']} 이어야 해요") unless ok
    fail!("#{path}: #{schema['minimum']} 이상") if schema["minimum"] && value < schema["minimum"]
    fail!("#{path}: #{schema['maximum']} 이하") if schema["maximum"] && value > schema["maximum"]
  when "boolean"
    fail!("#{path}: true/false 여야 해요") unless [true, false].include?(value)
  end
end

checked = 0
SPEC["paths"].each do |route, ops|
  ops.each do |method, op|
    next unless op.is_a?(Hash)
    bodies = []
    bodies << op.dig("requestBody", "content", "application/json")
    (op["responses"] || {}).each_value { |r| bodies << r.dig("content", "application/json") if r.is_a?(Hash) }
    bodies.compact.each do |media|
      (media["examples"] || {}).each do |name, ex|
        file = File.expand_path(ex["$ref"], File.dirname(SPEC_PATH))
        next unless File.exist?(file)
        data = JSON.parse(File.read(file))
        fail!("#{File.basename(file)}: 'value' 가 없어요") unless data.key?("value")
        validate(data["value"], media["schema"], "#{method.upcase} #{route} 예시 '#{name}'")
        checked += 1
      end
    end
  end
end

if $errors.empty?
  puts "✅ API 명세 검사 통과 (예시 #{checked}개)"
else
  puts $errors.map { |e| "✗ #{e}" }
  exit 1
end
