Pod::Spec.new do |spec|
  spec.name = 'LlamaFrameworkBinary'
  spec.version = '7472.0.0'
  spec.summary = 'Official llama.cpp XCFramework binary release'
  spec.homepage = 'https://github.com/ggml-org/llama.cpp'
  spec.license = { :type => 'MIT' }
  spec.authors = { 'ggml-org' => 'opensource@ggml.ai' }
  spec.platform = :ios, '15.0'
  spec.source = { :path => '.' }
  spec.vendored_frameworks = 'llama.xcframework'
  spec.preserve_paths = 'llama.xcframework'
end
