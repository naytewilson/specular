cask "specular" do
  version "3.1.0"
  sha256 "7db792be300c7b7af71363bf21b72de0cdf33903447614c34741e258baeb74e2"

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
