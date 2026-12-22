#!/usr/bin/env ruby
# Turns on the iPad/iPhone child lock (Apple's Screen Time API) in this checkout before a build:
#   - adds the HallyActivity (counts minutes, locks at the limit) and HallyShield ("Süren doldu" page) extensions,
#   - adds the Family Controls entitlement to Hally,
#   - sets HallyFamilyControls = true in Info.plist so the app offers the child lock on iOS.
#
# Run it only for builds that can be signed with Family Controls: the CI compile check (no signing) and Codemagic once
# Apple has approved "Family Controls (Distribution)" for app.hally, app.hally.HallyActivity and app.hally.HallyShield
# (codemagic.yaml runs it when HALLY_FAMILY_CONTROLS=true). Without the approval App Store signing fails, so the default
# build leaves all of this out. See docs/ios-family-controls.md.
#
# Usage (from mobile/ios): ruby scripts/family_controls.rb   (needs: gem install xcodeproj)
require 'xcodeproj'
Encoding.default_external = Encoding::UTF_8

Dir.chdir(File.expand_path('..', __dir__))
project = Xcodeproj::Project.open('Runner.xcodeproj')
runner = project.targets.find { |t| t.name == 'Runner' }
widgets = project.targets.find { |t| t.name == 'HallyWidgets' }

if project.targets.any? { |t| t.name == 'HallyActivity' }
  puts 'Family Controls already on'
  exit 0
end

shared = project.main_group.find_subpath('HallyChild', false).files.find { |f| f.path == 'ChildControls.swift' }
embed = runner.copy_files_build_phases.find { |b| b.name == 'Embed Foundation Extensions' }

{ 'HallyActivity' => ['HallyActivityMonitor.swift'], 'HallyShield' => ['HallyShieldConfiguration.swift'] }.each do |name, sources|
  target = project.new_target(:app_extension, name, :ios, '16.0', nil, :swift)
  group = project.main_group.new_group(name, name)
  sources.each { |s| target.source_build_phase.add_file_reference(group.new_reference(s)) }
  target.source_build_phase.add_file_reference(shared)
  group.new_reference('Info.plist')
  group.new_reference("#{name}.entitlements")
  png = File.join(name, 'ShieldCherry.png')
  target.resources_build_phase.add_file_reference(group.new_reference('ShieldCherry.png')) if File.exist?(png)

  target.build_configurations.each do |config|
    base = widgets.build_configurations.find { |c| c.name == config.name }&.build_settings || {}
    s = config.build_settings
    %w[CODE_SIGN_STYLE DEVELOPMENT_TEAM SWIFT_VERSION TARGETED_DEVICE_FAMILY].each { |k| s[k] = base[k] if base[k] }
    s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
    s['CODE_SIGN_ENTITLEMENTS'] = "#{name}/#{name}.entitlements"
    s['GENERATE_INFOPLIST_FILE'] = 'YES'
    s['INFOPLIST_FILE'] = "#{name}/Info.plist"
    s['IPHONEOS_DEPLOYMENT_TARGET'] = '16.0'
    s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
    s['PRODUCT_BUNDLE_IDENTIFIER'] = "app.hally.#{name}"
    s['PRODUCT_NAME'] = '$(TARGET_NAME)'
    s['SKIP_INSTALL'] = 'YES'
    s['SWIFT_VERSION'] ||= '5.0'
    s['TARGETED_DEVICE_FAMILY'] ||= '1,2'
  end
  # new_target links Foundation.framework with a hard-coded SDK path; system frameworks link through `import`.
  target.frameworks_build_phase.files.dup.each { |f| f.remove_from_project }

  runner.add_dependency(target)
  file = embed.add_file_reference(target.product_reference, true)
  file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end
project.files.select { |f| f.path.to_s.end_with?('Foundation.framework') && f.source_tree == 'DEVELOPER_DIR' }.each(&:remove_from_project)
project.save

# Hally's own entitlement and the Info.plist switch (added as text, so the files keep their layout).
def add_key(path, key, value)
  text = File.read(path, encoding: 'UTF-8')
  return if text.include?("<key>#{key}</key>")
  text.sub!(%r{</dict>\s*</plist>\s*\z}, "\t<key>#{key}</key>\n\t#{value}\n</dict>\n</plist>\n") or abort("#{path}: no closing </dict>")
  File.write(path, text)
end
add_key('Runner/Runner.entitlements', 'com.apple.developer.family-controls', '<true/>')
add_key('Runner/Info.plist', 'HallyFamilyControls', '<true/>')

puts 'Family Controls on: HallyActivity + HallyShield added'
