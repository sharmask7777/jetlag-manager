Pod::Spec.new do |s|
  s.name             = 'jetlag_platform_plugin'
  s.version          = '1.0.0'
  s.summary          = 'jetlag_manager/* platform channels (clock, DB key, file protection).'
  s.description      = <<-DESC
Local plugin registering the clock / DB-key / file-protection channels on
every Flutter engine (main + workmanager background), so background
top-ups can open the encrypted user DB.
                       DESC
  s.homepage         = 'https://github.com/fluttercommunity/flutter_workmanager'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Jetlag Manager' => 'dev@example.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.frameworks       = 'AVFoundation', 'Vision'

  s.ios.deployment_target = '15.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
