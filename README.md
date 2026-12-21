# Gestion des boutiques — Flutter + Firebase

Une seule application (Android, iOS et web) pour piloter un réseau de boutiques de pièces moto et tricycle. Chaque utilisateur se connecte avec son compte et ne voit que ce que son rôle autorise :

| Rôle | Espace | Ce qu'il fait |
| --- | --- | --- |
| Propriétaire | `/owner` | Tableau de bord (chiffre d'affaires, pièces, dépenses, bénéfice réel), stock de toutes les boutiques, prix unique, commandes, demandes à valider, utilisateurs, autorisations du gérant, salaires et charges fixes |
| Vendeur | `/seller` | Ouverture de caisse après pointage, caisse avec catalogue, disponibilité dans les autres boutiques, paiement (espèces, Mobile Money, dette), dépenses, produits demandés, commandes clients, retours et échanges, fermeture de caisse |
| Gérant | `/stock` | Stock de ses boutiques, corrections de quantité et photos, entrées, transferts, pièces abîmées, dépenses, et les fonctions que le propriétaire lui a ouvertes (validées par le propriétaire) |
| Magasinier | `/stock` | Stock de sa boutique, entrées, transferts, pièces abîmées, dépenses |

## Structure

```
lib/
  main.dart                  démarrage, cache hors ligne, émulateurs
  app/router.dart            routes et redirection selon le rôle
  app/theme.dart             couleurs et thème
  core/                      configuration, formats, périodes, responsive, widgets communs
  data/repository.dart       lectures et écritures Firestore, appels aux Cloud Functions
  data/providers.dart        fournisseurs Riverpod
  models/models.dart         modèles de données
  features/
    auth/                    connexion
    shell/                   navigation adaptée à la largeur d'écran
    owner/                   écrans du propriétaire
    seller/                  caisse et écrans du vendeur
    stock/                   écrans du gérant et du magasinier
    common/                  dépenses (partagées)
    profile/                 profil, photo, code de pointage
    attendance/              présences : ma présence, tablette, équipe, horaires
functions/                   Cloud Functions TypeScript (stock, coût moyen, bénéfice, demandes, comptes)
firestore.rules              sécurité par rôle
firestore.indexes.json       index composites nécessaires
storage.rules                photos des produits
```

## Principes techniques

- **Le serveur applique, l'application déclare.** Une vente, une entrée, un transfert ou une pièce abîmée est un document créé par l'application ; une Cloud Function met à jour le stock, le coût moyen pondéré (CMP) et l'historique des mouvements dans une transaction. Les clients ne peuvent pas écrire le stock (voir `firestore.rules`).
- **Rien de sensible ne s'applique sans le propriétaire.** Retours, échanges, dettes et propositions du gérant créent une demande ; seule la fonction `decideRequest`, appelée par le propriétaire, les applique.
- **Bénéfice réel.** `profitReport` répartit les dépenses de la période sur les pièces vendues et sur le stock, au prorata de leur valeur d'achat (`functions/src/profit.ts`, testé).
- **Hors ligne.** Firestore garde les données sur l'appareil. La caisse enregistre ventes, dépenses et demandes sans internet (`runOffline` dans `core/widgets.dart`) ; tout part au retour du réseau.
- **Responsive.** Trois largeurs (`core/responsive.dart`) : téléphone (barre en bas), tablette (rail), ordinateur (menu latéral, tableaux, panneaux côte à côte). La caisse affiche le panier à droite sur tablette.

## Démarrage

### 1. Prérequis

- Flutter 3.27 ou plus récent, Node.js 22, Firebase CLI (`npm i -g firebase-tools`), FlutterFire CLI (`dart pub global activate flutterfire_cli`).
- Un projet Firebase avec Authentication (e-mail et mot de passe), Firestore, Storage et le forfait Blaze (nécessaire aux Cloud Functions).

### 2. Générer les dossiers des plateformes

Le zip contient le code ; créez les dossiers Android, iOS et web dans le projet :

```bash
cd gestion_boutiques
flutter create . --platforms=android,ios,web --org cd.votreentreprise
flutter pub get
```

Pour iOS, ajoutez `NSPhotoLibraryUsageDescription` dans `ios/Runner/Info.plist` (choix de la photo d'un produit).

### 3. Relier Firebase

Le projet est relié à **gestion-boutiques-cd** (`.firebaserc`). Les applications web, Android
(`cd.gestionboutiques.gestion_boutiques`) et iOS (`cd.gestionboutiques.gestionBoutiques`) y sont
enregistrées ; leur configuration est dans `lib/firebase_options.dart`, `android/app/google-services.json`
et `ios/Runner/GoogleService-Info.plist`. L'alias `demo` (`firebase use demo`) reste disponible pour les émulateurs.

Dans la console Firebase : forfait Blaze, Firestore (`europe-west1`), Authentication › E-mail/Mot de passe, Storage.

### 4. Travailler avec les émulateurs (recommandé)

```bash
cd functions && npm install && cd ..
firebase emulators:start

# dans un autre terminal : données de démonstration
cd functions
export FIRESTORE_EMULATOR_HOST=127.0.0.1:8085
export FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9098
export GCLOUD_PROJECT=<id-du-projet>
npm run seed
```

Puis lancez l'application avec la configuration VS Code « Application (émulateurs) », ou :

```bash
flutter run -d chrome --dart-define=USE_EMULATORS=true
```

Comptes créés par `npm run seed` (mot de passe `demo-1234`, code de pointage `4821`) :

| E-mail | Rôle |
| --- | --- |
| proprietaire@demo.local | Propriétaire |
| gerant@demo.local | Gérant de Kolwezi Centre (tableau de bord, ajout de produits et présences autorisés) |
| vendeur@demo.local | Vendeur de Kolwezi Centre |
| magasin@demo.local | Magasinière de Kolwezi Centre |

### 5. Déployer

```bash
firebase deploy --only functions
firebase deploy --only firestore       # règles et index
fvm flutter build web --release && firebase deploy --only hosting
fvm flutter build apk --release        # application Android des boutiques
```

Le site est publié à deux adresses, par la même commande : https://shekinah-boutiques.web.app (à donner aux
boutiques) et https://gestion-boutiques-cd.web.app (l'ancienne). Dans `firebase.json`, les deux blocs `hosting`
doivent rester identiques, sauf `site`.

Ne pas lancer `firebase deploy` seul : il inclut Storage, qui n'est pas utilisé (les photos des produits sont
dans Firestore, `productPhotos`). Garder le `&&` : sans lui, une compilation qui échoue laisse publier
l'ancienne version.

Si la création d'une fonction appelable échoue et que le déploiement suivant la met à jour, elle peut rester
fermée (erreur 403 de Google). Ouvrir l'accès, la fonction vérifie elle-même la connexion et le rôle :

```bash
gcloud run services add-iam-policy-binding <nom-en-minuscules> --region europe-west1 \
  --project gestion-boutiques-cd --member=allUsers --role=roles/run.invoker
```

Premier compte en production : un super admin, créé une seule fois. Il crée ensuite boutiques et comptes depuis l'application.

```bash
gcloud auth application-default login   # ou GOOGLE_APPLICATION_CREDENTIALS=<clé de compte de service>
cd functions
GCLOUD_PROJECT=gestion-boutiques-cd ADMIN_EMAIL=vous@exemple.com ADMIN_NAME="Votre nom" \
  ADMIN_PASSWORD='mot-de-passe' npm run bootstrap:admin
```

### 6. Application web installable (PWA)

Le site s'installe depuis le navigateur et s'ouvre sans internet après une première visite en ligne.
`web/service_worker.js` garde les fichiers de l'application ; Firestore garde les données. En ligne,
la dernière version publiée est toujours chargée : rien à changer à chaque déploiement.

### Mode test (données fictives)

Pour montrer l'application à un client : lui envoyer `https://shekinah-boutiques.web.app/?demo=1`. Le mode s'ouvre
aussi depuis l'écran de connexion (« Essayer avec des données test ») et depuis « Plus » chez le propriétaire. Un
bandeau bleu reste affiché et permet de changer de rôle ou de quitter.

Les données sont en mémoire (`lib/data/demo_repository.dart`) : rien n'est lu ni écrit dans Firebase, et tout repart
de zéro à chaque ouverture. Cette classe refait les calculs de `functions/src` : si une règle change là-bas (stock,
coût moyen, bénéfice, alertes), la changer aussi ici.

### 7. Solution de secours : serveur Render

Le projet a le forfait Blaze et utilise les Cloud Functions (section 5). Cette section ne sert que s'il faut
s'en passer.

`functions/src/server.ts` fait tourner les fonctions de `index.ts` sur un serveur Node ordinaire. Il écoute
les documents à traiter (`stockApplied`, `applied`, `outApplied`, `inApplied` à `false`) et rattrape au
démarrage ce qui attendait. Les photos des produits sont dans Firestore (`productPhotos`), pas dans Storage.

| Réglage Render | Valeur |
| --- | --- |
| Root Directory | `functions` |
| Build Command | `npm ci --include=dev && npm run build` |
| Start Command | `npm run start:server` |
| Health Check Path | `/wake` |
| `GOOGLE_APPLICATION_CREDENTIALS` | `/etc/secrets/firebase.json` (*Secret File* `firebase.json` : clé du compte de service) |

La clé du compte de service donne tous les droits sur la base : jamais dans Git. Publier ensuite le site avec
l'adresse du serveur :

```bash
fvm flutter build web --release --dart-define=SERVER_URL=https://shekinah-p38e.onrender.com && firebase deploy --only hosting
```

La publication est bloquée (`predeploy` dans `firebase.json`) si le site a été compilé avec une adresse `localhost`.
Garder le `&&` : sans lui, une compilation qui échoue laisse publier l'ancienne version.

L'offre gratuite s'endort après 15 minutes et met environ une minute à se réveiller ; Render la déconseille en
production. **Retour aux Cloud Functions :** suivre la section 5 en laissant Render allumé, pour qu'il traite les
documents en attente (les déclencheurs ne voient que les nouvelles écritures). Remplacer les APK compilés avec
`SERVER_URL`, suspendre le service, vérifier qu'une entrée de stock s'applique, puis supprimer la clé.

## Première connexion et présences

**Boutiques.** À créer en premier, dans Plus › Boutiques ou depuis le formulaire « Ajouter un utilisateur ».

**Première connexion.** Le propriétaire crée le compte sans mot de passe. Un code à 6 chiffres s'affiche une seule fois
(7 jours, 5 essais) ; il le transmet de vive voix, par copie ou par WhatsApp. La personne touche « Première connexion »,
choisit son mot de passe et complète son profil. Nouveau code : Utilisateurs › ⋯. Aucun e-mail ni SMS n'est envoyé.
Le message à transmettre contient un lien qui remplit l'e-mail (`/#/activate?email=…`), jamais le code.

**« Connexion refusée ».** Le message est le même dans tous les cas, pour ne pas révéler les adresses enregistrées. La
raison est dans les journaux d'`activateAccount` : `unknown_email` (faute de frappe : Utilisateurs › ⋯ › Corriger
l'e-mail), `no_code`, `wrong_code`, `too_many`, `expired`, `disabled`. Les codes du mode test sont fictifs.

```bash
gcloud logging read 'resource.labels.service_name="activateaccount" AND jsonPayload.reason:*' \
  --project gestion-boutiques-cd --freshness=7d --format='value(timestamp,jsonPayload.reason)'
```

**Gérant de plusieurs boutiques.** Utilisateurs › ⋯ › Boutiques du gérant (`setManagerShops`). Il agit dans une boutique
à la fois, choisie en haut de son accueil. `shopId` est la principale (ses absences y sont comptées), `shopIds` toutes ses
boutiques, `viewShopId` celle qui est ouverte. La règle est écrite trois fois, à changer ensemble : `activeShop` dans
`functions/src/stock.ts` et `lib/models/models.dart`, `myShop` dans `firestore.rules`.

**Corriger une quantité ou une photo.** Dans la fiche du produit : propriétaire (toutes les boutiques) et gérant (boutique
ouverte). `adjustStock` applique tout de suite, avec un motif, sans changer le coût moyen ; internet est nécessaire.

**Réductions.** Le vendeur touche une ligne du panier pour baisser son prix, puis donne un motif au paiement. La vente
n'attend pas. Le serveur compare au prix catalogue : un prix plus bas non signalé est montré aussi. Le propriétaire voit
tout dans « Réductions et corrections ». Calcul en deux langages : `saleDiscount` dans `functions/src/stock.ts` et
`lib/core/discount.dart`.

**Changer un employé de boutique.** Utilisateurs › ⋯ › Changer de boutique (propriétaire ou super admin,
`setManagerShops`) : une boutique pour un vendeur ou un magasinier, plusieurs pour un gérant. Ses pointages et sa caisse
suivent la nouvelle boutique ; un vendeur dont la caisse est ouverte doit la fermer avant.

**Employé parti : suspendre le compte.** `setUserActive` désactive la connexion et révoque ses sessions ; l'application
le déconnecte aussitôt et les règles (Firestore et Storage) lui refusent toute lecture et écriture, même avec un jeton
encore valable. Ses ventes et présences restent. Vérifié par `npm run test:rules` et `npm run test:e2e`.

**Supprimer un compte.** Super admin seulement, dans Utilisateurs › ⋯ (`deleteUser`). C'est définitif ; ventes,
dépenses et présences restent. Pour bloquer quelqu'un temporairement, le suspendre.

**Adresse des boutiques.** Province, puis ville ou territoire, puis commune, choisies dans les listes de la RDC
(`lib/core/drc_places.dart` : 26 provinces, villes, communes, territoires ; « Autre… » pour un nom absent), puis quartier,
avenue et numéro. Toucher la carte sur la boutique, ou « Je suis sur place », place le point et remplit les champs vides
d'après OpenStreetMap ; « Remplacer par l'adresse trouvée » écrase les autres. Avant l'enregistrement, l'adresse, le point
et le rayon sont rappelés ; une position GPS à plus de 50 m près demande confirmation.

**Mise en service**, dans Présences › Horaires et emplacements :

1. Enregistrer l'horaire général : les absences comptent à partir de ce jour. Il contient aussi les heures de caisse.
2. Régler l'emplacement et le rayon de chaque boutique, sur place.
3. Sur la tablette, connecté en propriétaire : « Enregistrer cet appareil comme tablette ». Se déconnecter, puis y laisser
   un compte de la boutique. La tablette doit être à l'heure automatique, sinon ses QR sont refusés.
4. Ouvrir « Présences de son équipe » au gérant, dans Autorisations.

**Pointer**, au choix :

| | Étapes | Vérifié par le serveur |
| --- | --- | --- |
| Son appareil (application ou site) | « Pointer mon arrivée », puis « Confirmer » | compte connecté ; heure du clic, position et photo jointes si possible, sans bloquer |
| Tablette | son nom, son code à 4 chiffres, photo | clé de la tablette ; code, bloqué 15 min après 5 erreurs |

Le serveur accepte encore le QR de la tablette avec empreinte (méthode `phone`), pour les applications pas encore à jour.

L'application déclare (`attendancePunches`), `onPunchCreated` vérifie et tient `attendance`. Sont refusés : position
simulée, code faux, seconde arrivée, départ avant l'arrivée ; et sur la tablette, hors du rayon ou sans position GPS
(boutique placée sur la carte). Sont acceptés mais « à vérifier » : depuis son appareil, position absente, lointaine ou
imprécise ; plus de 10 minutes d'écart avec l'heure du serveur (donc aussi un pointage hors ligne envoyé plus tard) ;
photo manquante sur la tablette. Une correction demande un motif et garde les anciennes valeurs.
Les présences ne changent ni les salaires ni le bénéfice.

Les calculs existent en deux langages, à changer ensemble : `functions/src/attendance.ts` et `lib/core/attendance.dart`.

## Caisse du vendeur

Une caisse par vendeur et par jour de la boutique : `cashSessions/<compte>_<jour>`.

1. **Ouverture** : seulement après un pointage d'arrivée accepté ce jour-là (ou saisi par un responsable), et dans les
   heures de caisse fixées par le propriétaire (Présences › Horaires : « Ouverture de la caisse dès… jusqu'à… » ;
   par défaut, l'horaire de la boutique).
2. **Caisse ouverte** : ventes, dépenses de caisse et encaissements de dettes portent `cashSessionId` ; les règles les
   refusent si cette caisse n'est pas ouverte. Une vente faite hors ligne part avant la fermeture et reste acceptée.
3. **Fermeture** : montant compté, écart signalé, puis plus rien jusqu'au lendemain. Le vendeur ne peut pas rouvrir.
4. **Réouverture** : le propriétaire seul, dans Caisses (menu Plus), comptée dans `reopenCount`.

Les mêmes conditions sont dans `firestore.rules` (`checkedInToday`, `inCashHours`, `tillOpen`), dans le mode test
(`lib/data/demo_repository.dart`) et dans l'écran `CashGate` (`lib/features/seller/cash_gate.dart`). Le gérant et le
magasinier n'ont pas de caisse.

## Vérifications

```bash
fvm flutter analyze
fvm flutter test                  # écrans, mode test, caisse, adresses
cd functions && npm test          # calcul du bénéfice, CMP, alertes de rupture, pointages
npm run test:rules                # règles Firestore sur l’émulateur (caisse, compte suspendu)
npm run test:e2e                  # de bout en bout avec les Functions : pointage, caisse, vente, stock, comptes
```

## Données Firestore

| Collection | Contenu | Écrit par |
| --- | --- | --- |
| `users` | profil, rôle, boutiques, autorisations du gérant, monnaie d'affichage (`currency` : `CDF` par défaut ou `USD` ; les montants restent enregistrés en dollars) | Functions ; boutique ouverte par le gérant ; monnaie par chacun |
| `shops`, `settings/app`, `settings/catalog` | boutiques (province, ville ou territoire, commune, quartier, avenue, numéro, point et rayon), taux du dollar, engins, marques, catégories | propriétaire |
| `products` | catalogue, prix unique, coût moyen, quantité totale ; catalogue de départ importable (`lib/data/starter_catalog.dart`) | propriétaire, super admin ; coût et quantité par Functions |
| `stock` (`<boutique>_<produit>`) | quantité par boutique | Functions uniquement |
| `movements` | historique de chaque mouvement de stock, corrections comprises (avant, après, motif) | Functions uniquement |
| `sales` | ventes (prix payé, prix catalogue, réduction et motif), retours et échanges (lignes négatives pour les pièces rendues) | vendeur ; retours et échanges par Functions |
| `expenses`, `fixedCharges` | dépenses, salaires, loyers | tous (caisse) ; propriétaire |
| `requests` | demandes à valider | vendeur, gérant ; décision par Functions |
| `stockEntries`, `transfers`, `damages` | mouvements déclarés par le magasin | gérant, magasinier |
| `supplierOrders`, `demandedProducts`, `customerOrders` | commandes et demandes clients | propriétaire, vendeurs |
| `supplierOrderEstimates` (`<commande>`) | bénéfice prévu : prix, frais, charges et stock figés le jour de la commande | propriétaire (seul à le lire) |
| `stockAlerts` | ruptures, recalculées chaque nuit | Functions uniquement |
| `attendancePunches`, `punchPhotos` | pointages déclarés et leurs photos (supprimées après 60 jours) | personnel ; vérification par Functions |
| `attendance` (`<compte>_<jour>`) | journée de chaque personne et corrections | Functions uniquement |
| `settings/attendance` | horaires, heures de caisse, jours fermés, mise en service | propriétaire |
| `attendanceDevices` | tablettes de pointage | Functions ; retrait par le propriétaire |
| `userPhotos` | photos de profil | chacun la sienne |
| `userSecrets`, `deviceSecrets` | codes hachés, clés des téléphones et des tablettes | Functions ; illisibles par l'application |
| `cashSessions` (`<compte>_<jour>`) | ouverture, fermeture, écart et réouvertures de la caisse | vendeur ; réouverture par le propriétaire |

## Suite du travail

- Notifications (Firebase Cloud Messaging) : nouvelle demande, écart de caisse, rupture.
- Reçu imprimable ou partageable après une vente (PDF, imprimante thermique Bluetooth).
- Suivi des remboursements de dettes clients.
- Facture normalisée DGI, si le client y est assujetti.
- Connexion par numéro de téléphone (Firebase Auth, SMS) à la place de l'e-mail.
- Tests de widgets et tests des règles Firestore avec l'émulateur.
