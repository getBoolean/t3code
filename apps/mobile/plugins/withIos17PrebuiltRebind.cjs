const fs = require("node:fs");
const path = require("node:path");

const { withDangerousMod } = require("expo/config-plugins");

const MARKER = "# t3code: rebind prebuilt ReactNativeDependencies libc++ imports for iOS 17";

// Runs in post_integrate so the build phase lands after CocoaPods' `[CP] Embed Pods Frameworks`,
// keeping the outer ReactNativeDependencies.xcframework _CodeSignature untouched.
const POST_INTEGRATE_BLOCK = `
${MARKER}
post_integrate do |installer|
  phase_name = '[T3] Rebind ReactNativeDependencies for iOS 17'
  installer.aggregate_targets.each do |aggregate_target|
    user_project = aggregate_target.user_project
    changed = false
    aggregate_target.user_targets.each do |target|
      next if target.shell_script_build_phases.any? { |p| p.name == phase_name }
      phase = target.new_shell_script_build_phase(phase_name)
      phase.always_out_of_date = '1'
      phase.shell_script = <<~'SH'
        set -euo pipefail
        BIN="\${TARGET_BUILD_DIR}/\${FRAMEWORKS_FOLDER_PATH}/ReactNativeDependencies.framework/ReactNativeDependencies"
        if [ ! -f "$BIN" ]; then
          exit 0
        fi
        python3 "\${SRCROOT}/../scripts/rebind-ios17-rndeps.py" "$BIN"
        # ReactNativeDependencies ships ad-hoc signed; always refresh the signature after patching
        # so arm64 simulators and sideload re-signers never see an invalidated code directory.
        if [ "\${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "\${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
          /usr/bin/codesign --force --sign "\${EXPANDED_CODE_SIGN_IDENTITY}" --preserve-metadata=identifier,entitlements "$BIN"
        else
          /usr/bin/codesign --force --sign - "$BIN"
        fi
      SH
      changed = true
    end
    user_project.save if changed
  end
end
`;

module.exports = function withIos17PrebuiltRebind(config) {
  return withDangerousMod(config, [
    "ios",
    (nextConfig) => {
      const podfilePath = path.join(nextConfig.modRequest.platformProjectRoot, "Podfile");
      const podfile = fs.readFileSync(podfilePath, "utf8");
      if (podfile.includes(MARKER)) {
        return nextConfig;
      }
      fs.writeFileSync(podfilePath, `${podfile.trimEnd()}\n${POST_INTEGRATE_BLOCK}`, "utf8");
      return nextConfig;
    },
  ]);
};
