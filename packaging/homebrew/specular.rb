cask "specular" do
  version "2.0.0"
  sha256 "130fa3fb99d80b1f958f6e4bfb7d94d42fd9f2b28836c01006d935f8921ab6ec"

  url "https://github.com/naytewilson/specular/releases/download/v#{version}/Specular-#{version}-arm64.dmg"
  name "Specular"
  desc "Liquid glass utility HUD, spatial window tiler, and ephemeral media/model toolkit"
  homepage "https://github.com/naytewilson/specular"

  depends_on arch: :arm64
  depends_on macos: ">= :sequoia"

  app "Specular.app"

  zap trash: [
    "~/Library/Application Support/Specular",
    "~/Library/Caches/org.macbrains.specular",
    "~/Library/Preferences/org.macbrains.specular.plist",
    "~/Library/Saved Application State/org.macbrains.specular.savedState",
  ]
end
