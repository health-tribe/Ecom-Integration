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
}
subprojects {
    project.evaluationDependsOn(":app")
}

subprojects {
    pluginManager.withPlugin("com.android.library") {
        val androidExtension = extensions.findByName("android") ?: return@withPlugin

        val getNamespace =
            androidExtension.javaClass.methods.find {
                it.name == "getNamespace" && it.parameterCount == 0
            } ?: return@withPlugin
        val setNamespace =
            androidExtension.javaClass.methods.find {
                it.name == "setNamespace" && it.parameterCount == 1
            } ?: return@withPlugin

        val currentNamespace = getNamespace.invoke(androidExtension) as? String
        if (!currentNamespace.isNullOrBlank()) return@withPlugin

        val manifestFile = project.file("src/main/AndroidManifest.xml")
        val manifestNamespace =
            if (manifestFile.exists()) {
                Regex("""package\s*=\s*"([^"]+)"""")
                    .find(manifestFile.readText())
                    ?.groupValues
                    ?.getOrNull(1)
            } else {
                null
            }

        val safeProjectName = project.name.replace(Regex("[^A-Za-z0-9_]"), "_")
        val fallbackNamespace = manifestNamespace ?: "com.healthtribe.$safeProjectName"
        setNamespace.invoke(androidExtension, fallbackNamespace)
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
