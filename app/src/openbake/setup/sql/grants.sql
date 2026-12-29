-- Grants for service login roles (security-architecture.md 5). Applied by the migrate service
-- after every migration. Service roles get EXECUTE on named functions, not table rights, so a
-- new table is never reachable by default.
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM web_app;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM web_app;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM web_app;
REVOKE CREATE ON SCHEMA public FROM web_app;
GRANT USAGE ON SCHEMA public TO web_app;
GRANT EXECUTE ON FUNCTION openbake_health() TO web_app;
