# Dukaa

« Boutique » en swahili. Un commerçant crée sa boutique en ligne en 2 minutes ; ses clients commandent depuis un lien et la commande arrive sur son WhatsApp.

## Fichiers

| Fichier | Rôle |
|---|---|
| `index.html` | Page de vente |
| `app.html` | Espace commerçant : connexion, création de boutique, tableau de bord |
| `b.html` | Vitrine publique, servie à l'adresse `/b/nom-de-la-boutique` |
| `commun.css`, `commun.js` | Couleurs, polices, réglages et outils partagés (clé publique seulement) |
| `vendor/qrcode.js` | Générateur de QR code (MIT, Kazuhiko Arase) |
| `logo.png` | Logo Dukaa (panier tressé), à ajouter tel quel |
| `vercel.json` | Réécriture `/b/:slug` vers `b.html` et en-têtes de sécurité |
| `supabase/migrations/0001_dukaa.sql` | Base v1 et règles de sécurité (relançable) |
| `supabase/migrations/0002_dukaa_v2.sql` | Photos, catégories, logo, Storage, Realtime, limites (relançable) |

## Pile

- Supabase (PostgreSQL, comptes e-mail + mot de passe, RLS)
- HTML / JavaScript sans framework, `supabase-js` depuis jsDelivr (version figée + empreinte SRI)
- Hébergement Vercel (site statique)

Seule la clé **publique** (`sb_publishable_...`) est dans les pages. Ne jamais y mettre une clé `sb_secret_...`.

## Réglages Supabase après la mise en ligne

Authentication → URL Configuration :
- Site URL : `https://VOTRE-ADRESSE.vercel.app`
- Redirect URLs : `https://VOTRE-ADRESSE.vercel.app/**`
