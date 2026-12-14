// Dukaa · Edge Function « notifier »
// Envoie (1) l'e-mail de bienvenue quand un commerçant crée sa boutique,
//        (2) l'e-mail « Nouvelle commande » à chaque commande.
// Appelée uniquement par les déclencheurs de la base (en-tête x-dukaa-secret).
// Les secrets viennent de Supabase → Edge Functions → Secrets, jamais du code :
//   RESEND_API_KEY   (collée par le propriétaire du projet)
//   NOTIFIER_SECRET  (le même que dans le coffre de la base)
//   RESEND_FROM      (ex. « Dukaa <commandes@dukaa.com> », une fois le domaine vérifié)
//   SITE_URL         (ex. https://dukaa.vercel.app)
import { createClient } from "jsr:@supabase/supabase-js@2";

const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY") ?? "";
const NOTIFIER_SECRET = Deno.env.get("NOTIFIER_SECRET") ?? "";
const FROM = Deno.env.get("RESEND_FROM") ?? "Dukaa <onboarding@resend.dev>";
const SITE = (Deno.env.get("SITE_URL") ?? "https://dukaa.vercel.app").replace(/\/$/, "");

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const SYMBOLES: Record<string, string> = { CDF: "FC", USD: "$" };
const nf = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 });
const montant = (n: number, d: string) => nf.format(n).replace(/ /g, " ") + " " + (SYMBOLES[d] ?? d);

function echapper(s: unknown): string {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
}

function egal(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

/** Gabarit sobre : logo, titre, texte, un seul bouton. */
function gabarit(titre: string, corpsHtml: string, bouton: string, lien: string): string {
  return `<!doctype html><html lang="fr"><body style="margin:0;background:#F6F1E9;font-family:Arial,Helvetica,sans-serif;color:#14110F">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F6F1E9;padding:24px 12px"><tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px;background:#FFFFFF;border:1px solid #E5DDD0;border-radius:12px">
<tr><td style="padding:24px 24px 8px"><img src="${SITE}/logo.png" width="36" height="36" alt="dukaa" style="display:inline-block;vertical-align:middle;border:0"> <span style="font-weight:bold;font-size:18px;vertical-align:middle">dukaa</span></td></tr>
<tr><td style="padding:8px 24px 0"><h1 style="font-size:22px;line-height:1.25;margin:0 0 12px">${titre}</h1>${corpsHtml}</td></tr>
<tr><td style="padding:16px 24px 28px"><a href="${lien}" style="display:inline-block;background:#0B6B4F;color:#FFFFFF;text-decoration:none;font-weight:bold;padding:14px 22px;border-radius:10px">${bouton}</a></td></tr>
</table>
<p style="font-size:12px;color:#6F675F;margin:16px 0 0">Dukaa · vos commandes arrivent sur WhatsApp</p>
</td></tr></table></body></html>`;
}

async function envoyer(a: string, sujet: string, html: string, texte: string) {
  const r = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${RESEND_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from: FROM, to: [a], subject: sujet, html, text: texte }),
  });
  if (!r.ok) throw new Error(`Resend ${r.status}: ${await r.text()}`);
}

async function emailProprietaire(proprietaire: string): Promise<string | null> {
  const { data, error } = await admin.auth.admin.getUserById(proprietaire);
  return error ? null : data.user?.email ?? null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Méthode non autorisée", { status: 405 });
  if (!egal(req.headers.get("x-dukaa-secret") ?? "", NOTIFIER_SECRET)) return new Response("Interdit", { status: 401 });
  if (!RESEND_API_KEY) return new Response("RESEND_API_KEY manquante", { status: 500 });

  let corps: { type?: string; id?: string };
  try { corps = await req.json(); } catch { return new Response("JSON invalide", { status: 400 }); }
  const { type, id } = corps;
  if (!id || !/^[0-9a-f-]{36}$/i.test(id)) return new Response("id invalide", { status: 400 });

  try {
    if (type === "bienvenue") {
      const { data: b } = await admin.from("boutiques").select("nom, slug, proprietaire").eq("id", id).single();
      if (!b) return new Response("Boutique introuvable", { status: 404 });
      const a = await emailProprietaire(b.proprietaire);
      if (!a) return new Response("E-mail introuvable", { status: 404 });
      const lienB = `${SITE}/b/${b.slug}`;
      const html = gabarit(
        `Bienvenue, ${echapper(b.nom)} est en ligne`,
        `<p style="margin:0 0 12px;line-height:1.5">Votre boutique est prête. Ajoutez vos produits avec une photo et un prix, puis partagez votre lien à vos clients :</p>
         <p style="margin:0 0 12px;font-family:monospace;font-size:15px">${echapper(lienB)}</p>
         <p style="margin:0;line-height:1.5;color:#6F675F">Vous avez 14 jours gratuits. Les commandes arrivent sur votre WhatsApp.</p>`,
        "Ajouter mes produits", `${SITE}/app.html`);
      await envoyer(a, `Bienvenue sur Dukaa, ${b.nom}`, html,
        `Votre boutique ${b.nom} est prête.\nAjoutez vos produits : ${SITE}/app.html\nVotre lien : ${lienB}\n14 jours gratuits.`);
    } else if (type === "commande") {
      const { data: c } = await admin.from("commandes")
        .select("numero, client_nom, client_tel, adresse, note, articles, total, boutique_id").eq("id", id).single();
      if (!c) return new Response("Commande introuvable", { status: 404 });
      const { data: b } = await admin.from("boutiques").select("nom, devise, proprietaire").eq("id", c.boutique_id).single();
      if (!b) return new Response("Boutique introuvable", { status: 404 });
      const a = await emailProprietaire(b.proprietaire);
      if (!a) return new Response("E-mail introuvable", { status: 404 });
      const articles = (Array.isArray(c.articles) ? c.articles : []) as { nom: string; qte: number; sous_total: number }[];
      const lignes = articles.map((l) =>
        `<tr><td style="padding:6px 0;border-bottom:1px solid #E5DDD0">${echapper(l.qte)} × ${echapper(l.nom)}</td><td align="right" style="padding:6px 0;border-bottom:1px solid #E5DDD0;white-space:nowrap">${echapper(montant(l.sous_total, b.devise))}</td></tr>`).join("");
      const total = montant(Number(c.total), b.devise);
      const html = gabarit(
        `Nouvelle commande <span style="font-family:monospace">${echapper(c.numero)}</span>`,
        `<p style="margin:0 0 12px;line-height:1.5"><strong>${echapper(c.client_nom)}</strong> · ${echapper(c.client_tel)}${c.adresse ? `<br>${echapper(c.adresse)}` : ""}${c.note ? `<br>Note : ${echapper(c.note)}` : ""}</p>
         <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:15px">${lignes}
         <tr><td style="padding:10px 0;font-weight:bold">Total</td><td align="right" style="padding:10px 0;font-weight:bold">${echapper(total)}</td></tr></table>`,
        "Voir la commande", `${SITE}/app.html`);
      const texte = `Nouvelle commande ${c.numero} · ${total}\n${c.client_nom} · ${c.client_tel}\n` +
        articles.map((l) => `${l.qte} × ${l.nom} : ${montant(l.sous_total, b.devise)}`).join("\n") + `\nTotal : ${total}\n${SITE}/app.html`;
      await envoyer(a, `Nouvelle commande ${c.numero} · ${total}`, html, texte);
    } else {
      return new Response("type inconnu", { status: 400 });
    }
    return new Response("ok");
  } catch (e) {
    console.error(e);
    return new Response("Erreur d'envoi", { status: 502 });
  }
});
