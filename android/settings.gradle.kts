pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositories { google(); mavenCentral() }
}
rootProject.name = "DarkmanHub"
include(":app")
project(":app").buildFileName = "app.gradle.kts"
