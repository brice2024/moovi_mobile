# moovi

une application de vtc

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Mises à jour par Shorebird

L'application est reliée à Shorebird (`shorebird.yaml`, appli « Moovi ») :
une correction du code Dart peut arriver sur les téléphones sans nouvelle
version sur les stores.

**Version des stores** : toujours construite avec Shorebird, sinon aucun
correctif ne s'y applique. La version et le numéro de build viennent de
`version:` dans `pubspec.yaml`. L'URL de l'API par défaut est celle de
production : ne pas passer `MOOVI_API_URL` (ou la même valeur à `release` et à
`patch`).

```sh
shorebird release --platforms android   # puis envoyer build/app/outputs/bundle/release/app-release.aab sur la Play Console
shorebird release --platforms ios       # sur un Mac avec Xcode
```

**Correctif** (code Dart seulement), essayé d'abord sur la piste `staging`.
`--release-version` est la version publiée sur les stores (ex. `1.0.2+5`) :

```sh
shorebird patch --platforms android --release-version 1.0.2+5 --track staging
shorebird preview --release-version 1.0.2+5 --track staging          # essai sur un téléphone branché
shorebird patches promote --release-version 1.0.2+5 --patch-number 1 # publication pour tous
```

L'application cherche un correctif à chaque lancement et le télécharge en
arrière-plan ; il s'applique au lancement suivant. Retrait d'un correctif :
`shorebird patches rollback`.

**Nouvelle version sur les stores obligatoire** pour tout changement natif
(Android, iOS), nouveau plugin, image, police ou permission : un correctif
Shorebird ne les transporte pas.
