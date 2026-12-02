cask "brim" do
  version "1.0.0"
  sha256 "6431d6f7409e4f75babada1eb150d875487bf7be054ca321676a3e3c3b0ffd66"

  url "https://github.com/rispika/Brim/releases/download/v#{version}/Brim-v#{version}.dmg"
  name "Brim"
  desc "Menu bar app to control battery charging on Apple Silicon MacBooks"
  homepage "https://github.com/rispika/Brim"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Brim.app"
end
