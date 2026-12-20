cask "shurongo" do
  version "0.1.1,16"
  sha256 "a0f3a91ef377be0354ca273b827a046aa95509eb55b3a13115e07f3d5aa68880"

  url "https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.14/Shurongo-0.1.1-beta.14-macOS-universal.zip"
  name "Shurongo"
  desc "SSH client with SFTP, Amazon S3 and port forwarding"
  homepage "https://ponickkhan.github.io/Shurongo/"

  auto_updates true
  depends_on macos: :sonoma

  app "Shurongo.app"

  zap trash: [
    "~/Library/Application Support/Shurongo/Activity",
    "~/Library/Preferences/local.shurongo.workspace.plist",
  ]

  caveats <<~EOS
    Shurongo is ad hoc signed and has not been notarized by Apple.
    First, open Shurongo from Applications. If macOS can't verify the
    developer and you trust this copy, choose
      System Settings → Privacy & Security → Open Anyway
    next to Shurongo and confirm when prompted.
    Stop if macOS reports malware or damage.
  EOS
end
