"use strict";
// Dukaa · réglages et outils communs.
// Clé PUBLIQUE seulement. Jamais de clé secrète (Supabase ou Resend) dans ce dépôt.
const DUKAA = {
  SUPABASE_URL: "https://kljwtapxpmpbtmjbcolr.supabase.co",
  SUPABASE_CLE_PUBLIQUE: "sb_publishable_DMOypztJUjqitaDG18nMqQ_ENgTK28z",
  WHATSAPP_ABONNEMENT: "+243971601855",
  DEVISES: [
    ["CDF", "Franc congolais (FC)"], ["USD", "Dollar américain ($)"],
    ["XAF", "Franc CFA BEAC (XAF)"], ["XOF", "Franc CFA BCEAO (XOF)"],
    ["KES", "Shilling kényan (KES)"], ["RWF", "Franc rwandais (RWF)"],
    ["UGX", "Shilling ougandais (UGX)"], ["TZS", "Shilling tanzanien (TZS)"],
    ["BIF", "Franc burundais (BIF)"], ["NGN", "Naira (NGN)"], ["GHS", "Cedi (GHS)"]
  ],
  COULEURS: ["#0B6B4F", "#1D4E89", "#0E7490", "#B4232A", "#9A3412", "#F2A93B", "#5B3A29", "#14110F"]
};

const SYMBOLES = { CDF: "FC", USD: "$" };
const _nf = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 });

/** 36000, "CDF" → "36 000 FC" */
function montant(n, devise) {
  return _nf.format(Number(n) || 0) + " " + (SYMBOLES[devise] || devise || "");
}

/** Crée un élément. Le texte est toujours inséré comme du texte, jamais comme du HTML. */
function el(tag, attrs, ...enfants) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === false || v == null) continue;
    if (k === "class") e.className = v;
    else if (k.startsWith("on") && typeof v === "function") e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v === true ? "" : v);
  }
  for (const c of enfants) if (c != null && c !== false) e.append(c);
  return e;
}

/** Une URL d'image n'est acceptée que si elle vient de notre Storage. */
function imageSure(url) {
  return typeof url === "string" && url.startsWith(DUKAA.SUPABASE_URL + "/storage/v1/object/public/produits/") ? url : null;
}

/** Couleur de texte lisible sur une couleur de fond. */
function couleurTexteSur(hex) {
  const v = (i) => { const c = parseInt(hex.slice(i, i + 2), 16) / 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); };
  const L = 0.2126 * v(1) + 0.7152 * v(3) + 0.0722 * v(5);
  return L > 0.4 ? "#14110F" : "#FFFFFF";
}

function lienWhatsApp(numero, texte) {
  return "https://wa.me/" + String(numero).replace(/[^0-9]/g, "") + (texte ? "?text=" + encodeURIComponent(texte) : "");
}

/** Affiche le logo Dukaa s'il existe, sinon garde seulement le nom. */
function preparerLogos() {
  document.querySelectorAll("img[data-logo]").forEach((img) => {
    img.addEventListener("error", () => img.remove(), { once: true });
    if (img.complete && img.naturalWidth === 0) img.remove();
  });
}
document.addEventListener("DOMContentLoaded", preparerLogos);
