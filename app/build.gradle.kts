plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// ملفات الـ APK تطلع باسم التطبيق: URROX-universal-release.apk …
base.archivesName.set("URROX")

android {
    namespace = "com.urrox.player"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.urrox.player"
        minSdk = 21            // أندرويد 5 — يشتغل على أغلب أجهزة TV Box القديمة
        targetSdk = 35
        // كل بناء على GitHub رقمه أكبر من اللي قبله → يتثبت كتحديث فوق القديم
        val build = (System.getenv("GITHUB_RUN_NUMBER") ?: "1").toInt()
        versionCode = 100 + build
        versionName = "1.0.$build"
        // نخلي العربي والإنجليزي بس (يصغّر حجم التطبيق)
        resourceConfigurations += listOf("ar", "en")
        vectorDrawables.useSupportLibrary = false
    }

    // مفتاح توقيع ثابت: لازم يكون نفس المفتاح بكل نسخة عشان أندرويد يقبل التحديث بدون حذف
    signingConfigs {
        create("urrox") {
            storeFile = file("urrox.jks")
            storePassword = "urrox2026"
            keyAlias = "urrox"
            keyPassword = "urrox2026"
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName("urrox")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
    // APK لكل معالج (أصغر حجم) + APK عام يشتغل على كل الأجهزة
    splits {
        abi {
            isEnable = true
            reset()
            include("armeabi-v7a", "arm64-v8a", "x86", "x86_64")
            isUniversalApk = true
        }
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.recyclerview:recyclerview:1.3.2")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.4.1")
    implementation("androidx.media3:media3-extractor:1.4.1")      // إعدادات بداية سريعة لبث TS
    implementation("androidx.media3:media3-ui:1.4.1")
    implementation("io.coil-kt:coil:2.7.0")
    implementation("androidx.webkit:webkit:1.12.1")      // سكربت داخل مشغل يوتيوب (التيزر يعبّي المكان)
}
