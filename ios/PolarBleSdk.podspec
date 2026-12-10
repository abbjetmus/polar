# PolarBleSdk for CocoaPods, built from Polar's own git tag.
#
# polar-ble-sdk 9.0.0 dropped CocoaPods (8.6.0 was the last pod on trunk, which
# went read-only on 2026-12-02); the SDK now ships only as a Swift package.
# This spec mirrors the 8.6.0 podspec and Package.swift at the same tag, so an
# app that stays on CocoaPods can still take new SDK releases. The app's
# Podfile points at it:
#
#   pod 'PolarBleSdk', :podspec => '.symlinks/plugins/polar/ios/PolarBleSdk.podspec'
#
# To move to a new SDK release, change `s.version`, check Package.swift at the
# new tag for changed dependencies or resources, and bump the `~>` in
# polar.podspec to match.
Pod::Spec.new do |s|
  s.name              = 'PolarBleSdk'
  s.version           = '9.1.0'
  s.summary           = 'SDK for Polar sensors'
  s.homepage          = 'https://github.com/polarofficial/polar-ble-sdk'
  s.license           = { :type => 'Custom', :file => 'Polar_SDK_License.txt' }
  s.authors           = 'Polar Electro Oy'
  s.swift_versions    = '5.0'
  s.cocoapods_version = '>= 1.10'
  s.source            = { :git => 'https://github.com/polarofficial/polar-ble-sdk.git', :tag => s.version.to_s }

  s.ios.deployment_target = '15.0'

  s.source_files  = 'sources/iOS/ios-communications/Sources/**/*.{swift,h}'
  s.exclude_files = '**/Tests/**/*', '**/*Tests*'
  s.resources     = ['sources/iOS/ios-communications/Sources/iOSCommunications/Resources/polar_device_capabilities.json']
  s.dependency 'SwiftProtobuf', '~> 1.0'
  s.dependency 'Zip', '~> 2.1.2'
end
