cask "brim" do
  # Keep the published DMG pinned until release. Update version and sha256 together
  # using the final GitHub release asset (see VERSIONING.md).
  version "1.0.0"
  sha256 "6431d6f7409e4f75babada1eb150d875487bf7be054ca321676a3e3c3b0ffd66"

  url "https://github.com/rispika/Brim/releases/download/v#{version}/Brim-v#{version}.dmg"
  name "Brim"
  desc "Menu bar app to control battery charging on Apple Silicon MacBooks"
  homepage "https://github.com/rispika/Brim"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Brim.app"
  binary "#{appdir}/Brim.app/Contents/Helpers/brim-daemon", target: "brim"

  uninstall quit:   "dev.brim.app",
            script: {
              executable: "#{appdir}/Brim.app/Contents/Helpers/brim-daemon",
              args:       ["uninstall"],
              sudo:       true,
            }

  zap trash: [
    "/etc/batt.sleep.json",
    "/etc/batt.state.json",
    "/etc/brim.json",
    "/etc/history",
    "/etc/schedules.json",
    "/Library/Application Support/Brim",
    "/tmp/brim.log",
    "~/Library/Preferences/dev.brim.app.plist",
  ]
end
