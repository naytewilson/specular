cask "specular" do
  version "3.0.0"
  sha256 "93f4551a07fb4ae7969cd012db4e1bb514cbfb58ece8350e4a17a6b4042f1fb7"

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
