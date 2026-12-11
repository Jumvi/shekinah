/**
 * Crée le premier compte super admin sur le vrai projet (une seule fois).
 * Les autres comptes se créent ensuite depuis l'application (fonction createStaffUser).
 *
 * Authentification : identifiants par défaut de Google (aucune clé à stocker) :
 *   gcloud auth application-default login
 *
 * Puis, depuis le dossier functions :
 *   GCLOUD_PROJECT=gestion-boutiques-cd ADMIN_EMAIL=vous@exemple.com ADMIN_NAME="Votre nom" \
 *   ADMIN_PASSWORD='mot-de-passe' npm run bootstrap:admin
 */
import {initializeApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
import {FieldValue, getFirestore} from 'firebase-admin/firestore';

const projectId = process.env.GCLOUD_PROJECT;
const email = process.env.ADMIN_EMAIL?.trim();
const password = process.env.ADMIN_PASSWORD;
const name = process.env.ADMIN_NAME?.trim() || 'Super Admin';

if (!projectId || !email || !password) {
  console.error('GCLOUD_PROJECT, ADMIN_EMAIL et ADMIN_PASSWORD sont obligatoires.');
  process.exit(1);
}
if (password.length < 8) {
  console.error('Mot de passe de 8 caractères minimum.');
  process.exit(1);
}

initializeApp({projectId});
const auth = getAuth();
const db = getFirestore();

async function main() {
  let uid: string;
  try {
    uid = (await auth.getUserByEmail(email!)).uid;
    console.log(`Le compte ${email} existe déjà dans Authentication : on le promeut admin.`);
  } catch {
    uid = (await auth.createUser({email: email!, password: password!, displayName: name})).uid;
  }
  await db.collection('users').doc(uid).set({
    name,
    email,
    phone: '',
    role: 'admin',
    shopId: null,
    active: true,
    permissions: [],
    viewRole: 'admin',
    viewShopId: null,
    createdAt: FieldValue.serverTimestamp(),
  });
  console.log(`Super admin prêt : ${email} (uid ${uid}) sur ${projectId}.`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
