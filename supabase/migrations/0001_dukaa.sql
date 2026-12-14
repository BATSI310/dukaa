-- =====================================================================
-- Dukaa v1 : boutiques, produits, commandes + sécurité (RLS)
-- Relançable sans danger : chaque objet est créé « s'il n'existe pas »
-- ou remplacé proprement.
-- =====================================================================

-- ---------- 1. TABLES ----------------------------------------------------

create table if not exists public.boutiques (
  id              uuid primary key default gen_random_uuid(),
  proprietaire    uuid not null unique default auth.uid()
                  references auth.users(id) on delete cascade,
  slug            text not null unique,
  nom             text not null,
  whatsapp        text not null,
  devise          text not null default 'USD',
  description     text,
  ville           text,
  theme_couleur   text not null default '#1F5F4A',
  theme_mode      text not null default 'clair',
  essai_jusqu_au  timestamptz not null default (now() + interval '14 days'),
  paye_jusqu_au   timestamptz,
  created_at      timestamptz not null default now(),
  constraint boutiques_slug_format   check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(slug) between 3 and 30),
  constraint boutiques_nom_longueur  check (char_length(btrim(nom)) between 1 and 80),
  constraint boutiques_whatsapp_fmt  check (whatsapp ~ '^\+[1-9][0-9]{7,14}$'),
  constraint boutiques_devise_liste  check (devise in ('CDF','USD','EUR','XAF','XOF','KES','RWF','UGX','TZS','BIF','NGN','GHS','ZAR','MAD')),
  constraint boutiques_desc_longueur check (description is null or char_length(description) <= 500),
  constraint boutiques_ville_long    check (ville is null or char_length(ville) <= 80),
  constraint boutiques_couleur_fmt   check (theme_couleur ~ '^#[0-9A-Fa-f]{6}$'),
  constraint boutiques_mode_liste    check (theme_mode in ('clair','sombre'))
);

create table if not exists public.produits (
  id          uuid primary key default gen_random_uuid(),
  boutique_id uuid not null references public.boutiques(id) on delete cascade,
  nom         text not null,
  prix        integer not null,
  actif       boolean not null default true,
  ordre       integer not null default 0,
  created_at  timestamptz not null default now(),
  constraint produits_nom_longueur check (char_length(btrim(nom)) between 1 and 120),
  constraint produits_prix_valide  check (prix between 0 and 1000000000)
);
create index if not exists produits_boutique_idx on public.produits (boutique_id, ordre);

create table if not exists public.commandes (
  id             uuid primary key default gen_random_uuid(),
  boutique_id    uuid not null references public.boutiques(id) on delete cascade,
  numero         text not null,
  client_nom     text not null,
  client_tel     text not null,
  client_adresse text,
  note           text,
  articles       jsonb not null,
  total          bigint not null,
  statut         text not null default 'nouvelle',
  created_at     timestamptz not null default now(),
  constraint commandes_numero_unique unique (boutique_id, numero),
  constraint commandes_statut_liste  check (statut in ('nouvelle','en_preparation','livree','annulee')),
  constraint commandes_total_positif check (total >= 0)
);
create index if not exists commandes_boutique_date_idx on public.commandes (boutique_id, created_at desc);

-- ---------- 2. DROITS (qui peut toucher quelles colonnes) -----------------
-- On retire tout, puis on rend uniquement le nécessaire.
-- Le commerçant ne peut PAS modifier essai_jusqu_au, paye_jusqu_au,
-- proprietaire ni la boutique d'un produit.

revoke all on public.boutiques, public.produits, public.commandes from anon, authenticated;

grant select on public.boutiques, public.produits to anon, authenticated;

grant insert (slug, nom, whatsapp, devise, description, ville, theme_couleur, theme_mode)
  on public.boutiques to authenticated;
grant update (slug, nom, whatsapp, devise, description, ville, theme_couleur, theme_mode)
  on public.boutiques to authenticated;

grant insert (boutique_id, nom, prix, actif, ordre) on public.produits to authenticated;
grant update (nom, prix, actif, ordre)              on public.produits to authenticated;

grant select          on public.commandes to authenticated;
grant update (statut) on public.commandes to authenticated;
-- Aucun droit d'insertion ni de suppression sur commandes.

-- ---------- 3. RLS ------------------------------------------------------

alter table public.boutiques enable row level security;
alter table public.produits  enable row level security;
alter table public.commandes enable row level security;

-- boutiques
drop policy if exists boutiques_lecture  on public.boutiques;
drop policy if exists boutiques_creation on public.boutiques;
drop policy if exists boutiques_maj      on public.boutiques;

create policy boutiques_lecture on public.boutiques
  for select to anon, authenticated using (true);

create policy boutiques_creation on public.boutiques
  for insert to authenticated
  with check (proprietaire = (select auth.uid()));

create policy boutiques_maj on public.boutiques
  for update to authenticated
  using      (proprietaire = (select auth.uid()))
  with check (proprietaire = (select auth.uid()));

-- produits
drop policy if exists produits_lecture  on public.produits;
drop policy if exists produits_creation on public.produits;
drop policy if exists produits_maj      on public.produits;

create policy produits_lecture on public.produits
  for select to anon, authenticated
  using (
    actif
    or exists (select 1 from public.boutiques b
               where b.id = produits.boutique_id and b.proprietaire = (select auth.uid()))
  );

create policy produits_creation on public.produits
  for insert to authenticated
  with check (exists (select 1 from public.boutiques b
                      where b.id = produits.boutique_id and b.proprietaire = (select auth.uid())));

create policy produits_maj on public.produits
  for update to authenticated
  using      (exists (select 1 from public.boutiques b
                      where b.id = produits.boutique_id and b.proprietaire = (select auth.uid())))
  with check (exists (select 1 from public.boutiques b
                      where b.id = produits.boutique_id and b.proprietaire = (select auth.uid())));

-- commandes : lecture et changement de statut par le propriétaire seulement
drop policy if exists commandes_lecture on public.commandes;
drop policy if exists commandes_maj     on public.commandes;

create policy commandes_lecture on public.commandes
  for select to authenticated
  using (exists (select 1 from public.boutiques b
                 where b.id = commandes.boutique_id and b.proprietaire = (select auth.uid())));

create policy commandes_maj on public.commandes
  for update to authenticated
  using      (exists (select 1 from public.boutiques b
                      where b.id = commandes.boutique_id and b.proprietaire = (select auth.uid())))
  with check (exists (select 1 from public.boutiques b
                      where b.id = commandes.boutique_id and b.proprietaire = (select auth.uid())));

-- ---------- 4. FONCTION passer_commande ----------------------------------
-- Seul chemin pour créer une commande. Les prix sont relus dans la base :
-- le navigateur ne peut pas tricher sur le total.
-- p_articles : [{"id": "<uuid produit>", "qte": 2}, ...]

drop function if exists public.passer_commande(text, jsonb, text, text, text);
drop function if exists public.passer_commande(text, jsonb, text, text, text, text);

create function public.passer_commande(
  p_slug     text,
  p_articles jsonb,
  p_nom      text,
  p_tel      text,
  p_note     text default null,
  p_adresse  text default null
)
returns table (numero text, total bigint, devise text, whatsapp text)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_b       public.boutiques%rowtype;
  v_lignes  jsonb  := '[]'::jsonb;
  v_total   bigint := 0;
  v_item    jsonb;
  v_id      uuid;
  v_qte     integer;
  v_pnom    text;
  v_pprix   integer;
  v_num     text;
  v_essais  integer := 0;
  v_alpha   constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_nom     text := btrim(coalesce(p_nom, ''));
  v_tel     text := btrim(coalesce(p_tel, ''));
begin
  select * into v_b from public.boutiques b where b.slug = lower(btrim(coalesce(p_slug, '')));
  if not found then
    raise exception 'Boutique introuvable' using errcode = 'P0002';
  end if;

  if p_articles is null or jsonb_typeof(p_articles) <> 'array' or jsonb_array_length(p_articles) = 0 then
    raise exception 'Le panier est vide' using errcode = '22023';
  end if;
  if jsonb_array_length(p_articles) > 50 then
    raise exception 'Trop d''articles (50 maximum)' using errcode = '22023';
  end if;
  if char_length(v_nom) < 1 or char_length(v_nom) > 80 then
    raise exception 'Nom invalide' using errcode = '22023';
  end if;
  if char_length(v_tel) < 6 or char_length(v_tel) > 20 then
    raise exception 'Téléphone invalide' using errcode = '22023';
  end if;

  for v_item in select value from jsonb_array_elements(p_articles) loop
    begin
      v_id  := (v_item ->> 'id')::uuid;
      v_qte := (v_item ->> 'qte')::integer;
    exception when others then
      raise exception 'Article invalide' using errcode = '22023';
    end;
    if v_id is null or v_qte is null or v_qte < 1 or v_qte > 100 then
      raise exception 'Quantité invalide' using errcode = '22023';
    end if;

    select p.nom, p.prix into v_pnom, v_pprix
      from public.produits p
     where p.id = v_id and p.boutique_id = v_b.id and p.actif;
    if not found then
      raise exception 'Un produit n''est plus disponible' using errcode = '22023';
    end if;

    v_total  := v_total + v_pprix::bigint * v_qte;
    v_lignes := v_lignes || jsonb_build_array(jsonb_build_object(
                  'id', v_id, 'nom', v_pnom, 'prix', v_pprix, 'qte', v_qte,
                  'sous_total', v_pprix::bigint * v_qte));
  end loop;

  loop
    v_num := '';
    for i in 1..4 loop
      v_num := v_num || substr(v_alpha, 1 + floor(random() * char_length(v_alpha))::integer, 1);
    end loop;
    begin
      insert into public.commandes
        (boutique_id, numero, client_nom, client_tel, client_adresse, note, articles, total)
      values
        (v_b.id, v_num, v_nom, v_tel,
         nullif(left(btrim(coalesce(p_adresse, '')), 200), ''),
         nullif(left(btrim(coalesce(p_note, '')), 500), ''),
         v_lignes, v_total);
      exit;
    exception when unique_violation then
      v_essais := v_essais + 1;
      if v_essais >= 20 then
        raise exception 'Réessayez dans un instant';
      end if;
    end;
  end loop;

  return query select v_num, v_total, v_b.devise, v_b.whatsapp;
end;
$$;

revoke all on function public.passer_commande(text, jsonb, text, text, text, text) from public;
grant execute on function public.passer_commande(text, jsonb, text, text, text, text) to anon, authenticated;
