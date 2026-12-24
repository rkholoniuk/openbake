from django.db import migrations

# Web reads nothing directly: it calls functions granted to its role (security-architecture.md 5).
HEALTH = """
CREATE FUNCTION openbake_health(OUT schema text, OUT installations bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT (SELECT name FROM public.django_migrations WHERE app = 'setup' ORDER BY id DESC LIMIT 1),
         (SELECT count(*) FROM public.installation)
$$;
REVOKE ALL ON FUNCTION openbake_health() FROM PUBLIC;
"""


class Migration(migrations.Migration):
    dependencies = [("setup", "0001_initial")]

    operations = [
        migrations.RunSQL(HEALTH, reverse_sql="DROP FUNCTION openbake_health();"),
    ]
