# URROX GPT (development branch)

Independent rebuild based on main, not a copy of ios-rebuild. See REBUILD.md for feature status.
This is an incomplete development build, not a release.

On a Mac with Xcode 26+ and XcodeGen:

    cd gptbuild
    xcodegen
    open URROXGPT.xcodeproj

Bundle ID com.urrox.gptbuild.test isolates the app's sandbox from URROX.
Do not use production account data for testing until the owner authorizes it.

The experimental IPA is built for physical devices only and uploaded as an unsigned GitHub Actions artifact. Re-sign using your existing installation method. No simulator is launched.
