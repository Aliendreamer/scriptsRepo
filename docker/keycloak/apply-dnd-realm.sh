#!/usr/bin/env bash
# Applies the Dnd realm's settings to a LIVE Keycloak whose Dnd realm was imported before they existed
# (--import-realm skips realms that already exist). Idempotent: safe to run again.
#   - dnd-web gets a service account with realm-management manage-users, view-users, query-users, view-realm
#     (view-realm is needed to list a realm role's members)
#     (the companion app manages users through Keycloak's admin API with it)
#   - the realm sends mail through Mailpit (mailpit:1025); swap for Resend later by changing smtpServer
#   - password reset is allowed
#   - the user profile has username and email only (keycloak-config/dnd-user-profile.json)
#   - login and email pages use the `dnd` theme (mounted from keycloak-themes/dnd); other realms are untouched
# Usage: docker/keycloak/apply-dnd-realm.sh   (with the stack running; KEYCLOAK_CONTAINER overrides the container)
set -euo pipefail

container="${KEYCLOAK_CONTAINER:-devinfra-keycloak-1}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
profile="$here/../keycloak-config/dnd-user-profile.json"

docker exec -i "$container" bash -s <<'IN_CONTAINER'
set -euo pipefail
kc=/opt/keycloak/bin/kcadm.sh
$kc config credentials --server http://localhost:8080 --realm master \
  --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null

client_id=$($kc get clients -r Dnd -q clientId=dnd-web --fields id --format csv --noquotes)
$kc update "clients/$client_id" -r Dnd -s serviceAccountsEnabled=true
# Sign-in/out and return addresses: localhost:5101 and the Traefik route dnd.pcc.localhost (full lists, so re-runs change nothing).
$kc update "clients/$client_id" -r Dnd \
  -s 'redirectUris=["http://localhost:5101/signin-oidc","http://localhost:5101/","http://dnd.pcc.localhost/signin-oidc","http://dnd.pcc.localhost/"]' \
  -s 'webOrigins=["http://localhost:5101","http://dnd.pcc.localhost"]' \
  -s 'attributes."post.logout.redirect.uris"=http://localhost:5101/signout-callback-oidc##http://localhost:5101/##http://dnd.pcc.localhost/signout-callback-oidc##http://dnd.pcc.localhost/'

sa_user=$($kc get "clients/$client_id/service-account-user" -r Dnd --fields id --format csv --noquotes)
$kc add-roles -r Dnd --uid "$sa_user" --cclientid realm-management \
  --rolename manage-users --rolename view-users --rolename query-users --rolename view-realm

$kc update realms/Dnd \
  -s 'smtpServer.host=mailpit' -s 'smtpServer.port=1025' \
  -s 'smtpServer.from=dnd@pcc.localhost' -s 'smtpServer.fromDisplayName=D&D Companion' \
  -s resetPasswordAllowed=true \
  -s loginTheme=dnd -s emailTheme=dnd
IN_CONTAINER

# The user profile goes in on stdin (-f -), so nothing is copied into the container.
docker exec -i "$container" bash -c '
set -euo pipefail
kc=/opt/keycloak/bin/kcadm.sh
$kc config credentials --server http://localhost:8080 --realm master \
  --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null
$kc update users/profile -r Dnd -f -' <"$profile"

echo "Dnd realm: dnd-web service account + realm-management roles, SMTP -> mailpit:1025, reset password on, client URIs incl. dnd.pcc.localhost, dnd theme, username+email profile."
