plugins {
    id("com.android.library")
}

// Moonlight's sources live in the pinned submodule at
// phone/third_party/moonlight-android and must never be edited there.
// The sync task below copies the files this app needs into this module's
// build folder, lays our whole-file edits from overlay/ over the top, and
// feeds only the result to the source set, so an edited file never
// compiles twice. Resources and the library manifest go through the same
// task. Native code builds straight from the submodule.
val moonlightUpstream = file("../../third_party/moonlight-android/app/src/main")
// Eager File (not a Provider): AGP 9 rejects Providers in source sets.
val moonlightGenerated = layout.buildDirectory.get().dir("generated/moonlight-src").asFile

if (!moonlightUpstream.resolve("java/com/limelight/Game.java").isFile) {
    throw GradleException(
        "Moonlight submodule is missing; run `git submodule update --init --recursive` from the repository root, then rebuild.",
    )
}

// App-UI files from Moonlight that the embedded player does not need.
// Kept as explicit paths so a submodule change fails loudly here instead
// of silently compiling screens this app never shows.
// The two overlay files are excluded from the upstream copy too, so the
// overlay below is the only source of those classes.
val droppedJavaSources = listOf(
    "com/limelight/Game.java",
    "com/limelight/utils/Dialog.java",
    "com/limelight/AppView.java",
    "com/limelight/HelpActivity.java",
    "com/limelight/PcView.java",
    "com/limelight/PosterContentProvider.java",
    "com/limelight/ShortcutTrampoline.java",
    "com/limelight/computers/ComputerDatabaseManager.java",
    "com/limelight/computers/ComputerManagerListener.java",
    "com/limelight/computers/ComputerManagerService.java",
    "com/limelight/computers/LegacyDatabaseReader.java",
    "com/limelight/computers/LegacyDatabaseReader2.java",
    "com/limelight/computers/LegacyDatabaseReader3.java",
    "com/limelight/discovery/DiscoveryService.java",
    "com/limelight/grid/AppGridAdapter.java",
    "com/limelight/grid/GenericGridAdapter.java",
    "com/limelight/grid/PcGridAdapter.java",
    "com/limelight/grid/assets/CachedAppAssetLoader.java",
    "com/limelight/grid/assets/DiskAssetLoader.java",
    "com/limelight/grid/assets/MemoryAssetLoader.java",
    "com/limelight/grid/assets/NetworkAssetLoader.java",
    "com/limelight/grid/assets/ScaledBitmap.java",
    "com/limelight/preferences/AddComputerManually.java",
    "com/limelight/preferences/ConfirmDeleteOscPreference.java",
    "com/limelight/preferences/LanguagePreference.java",
    "com/limelight/preferences/SeekBarPreference.java",
    "com/limelight/preferences/SmallIconCheckboxPreference.java",
    "com/limelight/preferences/StreamSettings.java",
    "com/limelight/preferences/WebLauncherPreference.java",
    "com/limelight/ui/AdapterFragment.java",
    "com/limelight/ui/AdapterFragmentCallbacks.java",
    "com/limelight/utils/CacheHelper.java",
    "com/limelight/utils/HelpLauncher.java",
    "com/limelight/utils/NetHelper.java",
    "com/limelight/utils/ServerHelper.java",
    "com/limelight/utils/ShortcutHelper.java",
    "com/limelight/utils/TvChannelHelper.java",
)

// Resources for the dropped screens above. Kept: ic_settings, activity_game,
// stream styles and strings, game_mode_config, network_security_config.
val droppedResources = listOf(
    "anim/boxart_fadein.xml",
    "anim/boxart_fadeout.xml",
    "drawable/app_icon.png",
    "drawable/ic_add.xml",
    "drawable/ic_channel.xml",
    "drawable/ic_computer.xml",
    "drawable/ic_help.xml",
    "drawable/ic_lime_layer.xml",
    "drawable/ic_lock.xml",
    "drawable/ic_pc_offline.xml",
    "drawable/ic_play.xml",
    "drawable/list_view_unselected.xml",
    "drawable-xhdpi/atv_banner.png",
    "drawable-xhdpi/no_app_image.png",
    "drawable-xhdpi/ouya_icon.png",
    "layout/activity_add_computer_manually.xml",
    "layout/activity_app_view.xml",
    "layout/activity_configure_virtual_controller.xml",
    "layout/activity_pc_view.xml",
    "layout/activity_stream_settings.xml",
    "layout/app_grid_item.xml",
    "layout/app_grid_item_small.xml",
    "layout/app_grid_view.xml",
    "layout/app_grid_view_small.xml",
    "layout/pc_grid_item.xml",
    "layout/pc_grid_view.xml",
    "layout-land/activity_pc_view.xml",
    "mipmap-hdpi/ic_launcher.png",
    "mipmap-hdpi/ic_launcher_foreground.png",
    "mipmap-hdpi/ic_pc_scut.png",
    "mipmap-hdpi/ic_pc_scut_foreground.png",
    "mipmap-mdpi/ic_launcher.png",
    "mipmap-mdpi/ic_launcher_foreground.png",
    "mipmap-mdpi/ic_pc_scut.png",
    "mipmap-mdpi/ic_pc_scut_foreground.png",
    "mipmap-xhdpi/ic_launcher.png",
    "mipmap-xhdpi/ic_launcher_foreground.png",
    "mipmap-xhdpi/ic_pc_scut.png",
    "mipmap-xhdpi/ic_pc_scut_foreground.png",
    "mipmap-xxhdpi/ic_launcher.png",
    "mipmap-xxhdpi/ic_launcher_foreground.png",
    "mipmap-xxhdpi/ic_pc_scut.png",
    "mipmap-xxhdpi/ic_pc_scut_foreground.png",
    "mipmap-xxxhdpi/ic_launcher.png",
    "mipmap-xxxhdpi/ic_launcher_foreground.png",
    "mipmap-xxxhdpi/ic_pc_scut.png",
    "mipmap-xxxhdpi/ic_pc_scut_foreground.png",
    "mipmap-anydpi-v26/ic_launcher.xml",
    "mipmap-anydpi-v26/ic_pc_scut.xml",
    "values/arrays.xml",
    "values/dimens.xml",
    "values/ic_launcher_background.xml",
    "values/ic_pc_scut_background.xml",
    "values-bg/strings.xml",
    "values-ckb/strings.xml",
    "values-cs/strings.xml",
    "values-de/strings.xml",
    "values-el/strings.xml",
    "values-eo/strings.xml",
    "values-es/strings.xml",
    "values-fa/strings.xml",
    "values-fr/strings.xml",
    "values-hu/strings.xml",
    "values-in/strings.xml",
    "values-it/strings.xml",
    "values-iw/strings.xml",
    "values-ja/strings.xml",
    "values-ko/strings.xml",
    "values-lv/strings.xml",
    "values-nb-rNO/strings.xml",
    "values-nl/strings.xml",
    "values-pl/strings.xml",
    "values-pt/strings.xml",
    "values-pt-rBR/strings.xml",
    "values-ro/strings.xml",
    "values-ru/strings.xml",
    "values-sv/strings.xml",
    "values-ta/strings.xml",
    "values-tr/strings.xml",
    "values-uk/strings.xml",
    "values-vi/strings.xml",
    "values-zh-rCN/strings.xml",
    "values-zh-rTW/strings.xml",
    "xml/backup_rules.xml",
    "xml/backup_rules_s.xml",
    "xml/locales_config.xml",
    "xml/preferences.xml",
)

val overlayJava = file("overlay/java")
val overlayManifest = file("overlay/AndroidManifest.xml")
val overlayRes = file("overlay/res")

val syncMoonlightSources = tasks.register<Sync>("syncMoonlightSources") {
    from("$moonlightUpstream/java") {
        into("java")
        exclude(droppedJavaSources)
    }
    from(overlayJava) {
        into("java")
    }
    from("$moonlightUpstream/res") {
        into("res")
        exclude(droppedResources)
    }
    if (overlayRes.isDirectory) {
        from(overlayRes) {
            into("res")
        }
    }
    from(overlayManifest)
    into(moonlightGenerated)
}

android {
    namespace = "com.limelight"
    compileSdk = 37
    buildToolsVersion = "36.0.0"
    ndkVersion = "28.2.13676358"

    defaultConfig {
        minSdk = 21
        buildConfigField("boolean", "ROOT_BUILD", "false")

        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }

        externalNativeBuild {
            ndkBuild {
                arguments("PRODUCT_FLAVOR=nonRoot")
            }
        }
    }

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        encoding = "UTF-8"
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    sourceSets {
        getByName("main") {
            manifest.srcFile(moonlightGenerated.resolve("AndroidManifest.xml"))
            java.srcDirs(moonlightGenerated.resolve("java"))
            res.srcDirs(moonlightGenerated.resolve("res"))
        }
    }

    externalNativeBuild {
        ndkBuild {
            path = file("../../third_party/moonlight-android/app/src/main/jni/Android.mk")
        }
    }

    lint {
        disable.add("MissingTranslation")
    }
}

tasks.named("preBuild") {
    dependsOn(syncMoonlightSources)
}

dependencies {
    implementation("org.bouncycastle:bcprov-jdk18on:1.85.2")
    implementation("org.bouncycastle:bcpkix-jdk18on:1.85")
    implementation("org.jcodec:jcodec:0.2.5")
    implementation("com.squareup.okhttp3:okhttp:5.5.0")
    implementation("org.jmdns:jmdns:3.6.3")
    implementation("com.github.cgutman:ShieldControllerExtensions:1.0.1")

    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
