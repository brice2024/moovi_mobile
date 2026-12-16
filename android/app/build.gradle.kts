import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    // Notifications push (Firebase Cloud Messaging) uniquement.
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Signature de production : android/key.properties (storeFile, storePassword,
// keyAlias, keyPassword). Un autre fichier peut être indiqué avec
// -Pmoovi.keyProperties=<chemin relatif au dossier android> (ex. en CI).
val keystorePropertiesFile = rootProject.file(
    (project.findProperty("moovi.keyProperties") as String?) ?: "key.properties"
)
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// Problème de configuration de la signature release (null si tout est prêt).
// Seuls les NOMS des clés manquantes sont cités, jamais leurs valeurs.
val releaseSigningProblem: String? = run {
    if (!keystorePropertiesFile.exists()) {
        return@run "fichier ${keystorePropertiesFile.path} introuvable"
    }
    val missing = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
        .filter { (keystoreProperties.getProperty(it) ?: "").isBlank() }
    if (missing.isNotEmpty()) {
        return@run "clé(s) absente(s) de ${keystorePropertiesFile.name} : ${missing.joinToString()}"
    }
    val store = file(keystoreProperties.getProperty("storeFile"))
    if (!store.exists()) "keystore introuvable (${store.name})" else null
}

// Clé du SDK Google Maps natif : jamais écrite en dur dans le dépôt.
// Ordre de recherche : variable d'environnement MAPS_API_KEY,
// android/local.properties (MAPS_API_KEY=...), puis GOOGLE_MAPS_MOBILE_API_KEY
// dans le fichier .env de l'API Moovi (../moovi_mobile-api/.env à côté de l'application).
fun resolveMapsApiKey(): String {
    System.getenv("MAPS_API_KEY")?.takeIf { it.isNotBlank() }?.let { return it }
    val localProps = rootProject.file("local.properties")
    if (localProps.exists()) {
        val props = Properties()
        FileInputStream(localProps).use { props.load(it) }
        props.getProperty("MAPS_API_KEY")?.takeIf { it.isNotBlank() }?.let { return it }
    }
    val apiEnv = rootProject.file("../../moovi_mobile-api/.env")
    if (apiEnv.exists()) {
        apiEnv.readLines()
            .map { it.trim() }
            .firstOrNull { it.startsWith("GOOGLE_MAPS_MOBILE_API_KEY=") }
            ?.substringAfter("=")
            ?.trim()
            ?.trim('"', '\'')
            ?.takeIf { it.isNotBlank() }
            ?.let { return it }
    }
    logger.warn("MOOVI : aucune clé Google Maps trouvée (MAPS_API_KEY) - la carte restera vide.")
    return ""
}

android {
    namespace = "wicotech.com.moovi"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    //ce que j'ai ajouté

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Requis par flutter_local_notifications.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "wicotech.com.moovi"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["MAPS_API_KEY"] = resolveMapsApiKey()
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            val storeFilePath = keystoreProperties["storeFile"] as String?
            storeFile = if (storeFilePath != null) file(storeFilePath) else null
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            // Jamais de repli sur la clé debug : sans signature de production,
            // le build release échoue (tâche mooviCheckReleaseSigning).
            if (releaseSigningProblem == null) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

// Le build release (APK, App Bundle, `flutter run --release`) échoue avec un
// message clair si la signature de production n'est pas configurée, au lieu
// de produire une application signée avec la clé debug.
val releaseSigningError = releaseSigningProblem
val mooviCheckReleaseSigning by tasks.registering {
    group = "verification"
    description = "Vérifie la configuration de la signature release (key.properties)."
    doLast {
        if (releaseSigningError != null) {
            throw GradleException(
                "MOOVI : build release impossible, signature de production non configurée " +
                    "($releaseSigningError). Créez android/key.properties (storeFile, " +
                    "storePassword, keyAlias, keyPassword) avec le keystore de production, " +
                    "ou utilisez un build debug."
            )
        }
    }
}
tasks.configureEach {
    if (name == "preReleaseBuild" || name == "assembleRelease" || name == "bundleRelease") {
        dependsOn(mooviCheckReleaseSigning)
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
