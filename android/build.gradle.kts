allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Fix: package `printing` (5.13.1) hardcode compileSdkVersion 30 di
    // android/build.gradle-nya sendiri, sehingga resource `android:attr/lStar`
    // (baru ada mulai API 31) gagal di-resolve saat AAPT verifikasi resource
    // module tsb ("Android resource linking failed"). Paksa semua subproject
    // pakai compileSdk yang sudah pasti tersedia (36 — plugin lain seperti
    // sqflite_android butuh minimal ini juga, pernah gagal di 35) tanpa
    // perlu bump versi package (bump ke printing 5.15+ butuh Dart SDK
    // 3.12+, belum tersedia). Harus di-register di sini (sebelum
    // evaluationDependsOn di bawah memaksa evaluasi) — afterEvaluate gagal
    // kalau project sudah evaluated.
    afterEvaluate {
        extensions.findByType<com.android.build.gradle.BaseExtension>()?.apply {
            compileSdkVersion(36)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
