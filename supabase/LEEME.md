# Activar la nube (Supabase)

1. Crea una cuenta en https://supabase.com y un proyecto nuevo (región: Europa, por ejemplo Frankfurt o París).
2. En el proyecto: **SQL Editor > New query**, pega todo `schema.sql` y pulsa **Run**.
3. **Authentication > URL Configuration**: en *Site URL* pon `https://manuelcardonarodriguez-crypto.github.io/tasador/` y añádela también en *Redirect URLs*.
4. **Project Settings > API**: copia la *Project URL* y la clave *anon public* y pásaselas a Claude (o pégalas en `index.html`, en `const SUPA=...`).

La clave *anon* es pública por diseño: la seguridad la ponen las reglas de `schema.sql` (cada tienda solo ve lo suyo). La clave *service_role* no se comparte nunca.

Copias: el plan gratuito no incluye copias automáticas de la base de datos; el plan Pro sí. Mientras tanto, la app guarda también una copia en cada dispositivo y el historial de cambios queda en la tabla `historial`.
