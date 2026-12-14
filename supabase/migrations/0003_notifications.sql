-- =====================================================================
-- Dukaa · déclencheurs d'e-mails (appellent l'Edge Function « notifier »)
-- Relançable sans danger. Une erreur d'envoi ne bloque JAMAIS une commande.
-- =====================================================================

create extension if not exists pg_net;

-- Schéma privé : non exposé par l'API, personne ne peut appeler ces fonctions.
create schema if not exists prive;
revoke all on schema prive from public, anon, authenticated;

-- Secret partagé avec la fonction, rangé dans le coffre chiffré (Vault).
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'notifier_secret') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'notifier_secret',
                                'En-tête x-dukaa-secret pour l''Edge Function notifier');
  end if;
end $$;

create or replace function prive.notifier()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_secret text;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'notifier_secret';
  perform net.http_post(
    url     := 'https://kljwtapxpmpbtmjbcolr.supabase.co/functions/v1/notifier',
    body    := jsonb_build_object('type', tg_argv[0], 'id', new.id),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-dukaa-secret', coalesce(v_secret, '')),
    timeout_milliseconds := 5000
  );
  return new;
exception when others then
  return new; -- on ne perd jamais une commande à cause d'un e-mail
end;
$$;
revoke all on function prive.notifier() from public, anon, authenticated;

drop trigger if exists boutiques_bienvenue on public.boutiques;
create trigger boutiques_bienvenue
  after insert on public.boutiques
  for each row execute function prive.notifier('bienvenue');

drop trigger if exists commandes_notifier on public.commandes;
create trigger commandes_notifier
  after insert on public.commandes
  for each row execute function prive.notifier('commande');
