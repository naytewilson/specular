cask "specular" do
  version "3.0.0"
  sha256 "968d713d0926944dd4c5cffd6ce5999cd174198e1f967864276001be35a42f4d"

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
