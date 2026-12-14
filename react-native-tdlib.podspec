require "json"

package = JSON.parse(File.read(File.join(__dir__, "package.json")))

Pod::Spec.new do |s|
  s.name         = "react-native-tdlib"
  s.version      = package["version"]
  s.summary      = "React Native wrapper for TDLib"
  s.homepage     = "https://github.com/vladlenskiy/react-native-tdlib"
  s.license      = { :type => "MIT" }
  s.author       = { "Vladlen Kaveev" => "vkaveev@outlook.com" }
  s.platform     = :ios, "12.0"
  s.source       = { :path => "." }
  s.source_files = "ios/**/*.h", "ios/**/*.mm"
  s.public_header_files = "ios/**/*.h"
  # Ship TDLib as an xcframework so both device and simulator slices are linked.
  s.vendored_frameworks = "ios/Libraries/tdjson/libtdjson.xcframework"
  s.pod_target_xcconfig = {
    "HEADER_SEARCH_PATHS" => "\"$(PODS_TARGET_SRCROOT)/ios/Libraries/tdjson/include\""
  }
  # Adds React-Core, the codegen output (RNTdLibSpec) and the other
  # TurboModule dependencies. Needs React Native 0.71 or newer.
  install_modules_dependencies(s)
end
