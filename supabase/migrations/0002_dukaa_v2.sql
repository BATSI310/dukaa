-- =====================================================================
-- Dukaa v2 : logo, photos, catégories, Storage, Realtime,
-- abonnement expiré refusé, limite de 20 commandes / 10 min par téléphone.
-- Relançable sans danger.
-- =====================================================================

-- ---------- 1. BOUTIQUES ------------------------------------------------
alter table public.boutiques add column if not exists logo_url text;

alter table public.boutiques drop constraint if exists boutiques_devise_liste;
alter table public.boutiques add  constraint boutiques_devise_liste
  check (devise in ('CDF','USD','XAF','XOF','KES','RWF','UGX','TZS','BIF','NGN','GHS'));

-- Une image ne peut venir que de NOTRE Storage (pas de lien externe ni javascript:)
alter table public.boutiques drop constraint if exists boutiques_logo_url_fmt;
alter table public.boutiques add  constraint boutiques_logo_url_fmt
  check (logo_url is null or (char_length(logo_url) <= 500
         and logo_url like 'https://kljwtapxpmpbtmjbcolr.supabase.co/storage/v1/object/public/produits/%'));

-- ---------- 2. PRODUITS -------------------------------------------------
alter table public.produits add column if not exists description text;
alter table public.produits add column if not exists photo_url   text;
alter table public.produits add column if not exists categorie   text;

alter table public.produits drop constraint if exists produits_desc_longueur;
alter table public.produits add  constraint produits_desc_longueur
  check (description is null or char_length(description) <= 300);
alter table public.produits drop constraint if exists produits_categorie_longueur;
alter table public.produits add  constraint produits_categorie_longueur
  check (categorie is null or char_length(btrim(categorie)) between 1 and 40);
alter table public.produits drop constraint if exists produits_photo_url_fmt;
alter table public.produits add  constraint produits_photo_url_fmt
  check (photo_url is null or (char_length(photo_url) <= 500
         and photo_url like 'https://kljwtapxpmpbtmjbcolr.supabase.co/storage/v1/object/public/produits/%'));

-- ---------- 3. COMMANDES ------------------------------------------------
do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'commandes' and column_name = 'client_adresse') then
    alter table public.commandes rename column client_adresse to adresse;
  end if;
end $$;
alter table public.commandes add column if not exists adresse text;

-- Téléphone en chiffres seulement, pour la limite anti-abus
alter table public.commandes add column if not exists tel_chiffres text
  generated always as (regexp_replace(client_tel, '[^0-9]', '', 'g')) stored;
create index if not exists commandes_tel_date_idx on public.commandes (tel_chiffres, created_at desc);

-- ---------- 4. DROITS PAR COLONNE ---------------------------------------
revoke all on public.boutiques, public.produits, public.commandes from anon, authenticated;

grant select on public.boutiques, public.produits to anon, authenticated;

grant insert (slug, nom, whatsapp, devise, description, ville, logo_url, theme_couleur, theme_mode)
  on public.boutiques to authenticated;
grant update (slug, nom, whatsapp, devise, description, ville, logo_url, theme_couleur, theme_mode)
  on public.boutiques to authenticated;

grant insert (boutique_id, nom, description, prix, photo_url, categorie, actif, ordre) on public.produits to authenticated;
grant update (nom, description, prix, photo_url, categorie, actif, ordre)              on public.produits to authenticated;

grant select          on public.commandes to authenticated;
grant update (statut) on public.commandes to authenticated;

-- ---------- 5. FONCTION passer_commande (v2) ----------------------------
drop function if exists public.passer_commande(text, jsonb, text, text, text);
drop function if exists public.passer_commande(text, jsonb, text, text, text, text);

create function public.passer_commande(
  p_slug     text,
  p_articles jsonb,
  p_nom      text,
  p_tel      text,
  p_adresse  text default null,
  p_note     text default null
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
  v_recent  integer;
  v_alpha   constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_nom     text := btrim(coalesce(p_nom, ''));
  v_tel     text := btrim(coalesce(p_tel, ''));
  v_telc    text := regexp_replace(coalesce(p_tel, ''), '[^0-9]', '', 'g');
begin
  select * into v_b from public.boutiques b where b.slug = lower(btrim(coalesce(p_slug, '')));
  if not found then
    raise exception 'Boutique introuvable' using errcode = 'P0002';
  end if;

  if v_b.essai_jusqu_au < now() and (v_b.paye_jusqu_au is null or v_b.paye_jusqu_au < now()) then
    raise exception 'Cette boutique ne prend pas de commandes en ligne pour le moment' using errcode = 'P0001';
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
  if char_length(v_tel) > 20 or char_length(v_telc) < 6 then
    raise exception 'Téléphone invalide' using errcode = '22023';
  end if;

  select count(*) into v_recent from public.commandes c
   where c.tel_chiffres = v_telc and c.created_at > now() - interval '10 minutes';
  if v_recent >= 20 then
    raise exception 'Trop de commandes avec ce numéro. Réessayez dans quelques minutes' using errcode = 'P0001';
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
        (boutique_id, numero, client_nom, client_tel, adresse, note, articles, total)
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

-- ---------- 6. STORAGE : bucket public « produits » ----------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('produits', 'produits', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = true,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Chaque commerçant n'écrit que dans son dossier : produits/<son id>/...
-- (Pas de règle de lecture publique : les images s'affichent par leur URL publique,
--  et personne ne peut lister les fichiers des autres.)
drop policy if exists produits_lecture_proprio on storage.objects;
drop policy if exists produits_envoi           on storage.objects;
drop policy if exists produits_maj             on storage.objects;
drop policy if exists produits_suppression     on storage.objects;

create policy produits_lecture_proprio on storage.objects
  for select to authenticated
  using (bucket_id = 'produits' and (storage.foldername(name))[1] = (select auth.uid())::text);

create policy produits_envoi on storage.objects
  for insert to authenticated
  with check (bucket_id = 'produits' and (storage.foldername(name))[1] = (select auth.uid())::text);

create policy produits_maj on storage.objects
  for update to authenticated
  using      (bucket_id = 'produits' and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'produits' and (storage.foldername(name))[1] = (select auth.uid())::text);

create policy produits_suppression on storage.objects
  for delete to authenticated
  using (bucket_id = 'produits' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- ---------- 7. REALTIME sur les commandes --------------------------------
-- La RLS s'applique : chaque commerçant ne reçoit que SES commandes.
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'commandes') then
    alter publication supabase_realtime add table public.commandes;
  end if;
end $$;
