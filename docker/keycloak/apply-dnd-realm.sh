#!/usr/bin/env bash
# Applies the Dnd realm's settings to a LIVE Keycloak whose Dnd realm was imported before they existed
# (--import-realm skips realms that already exist). Idempotent: safe to run again.
#   - dnd-web gets a service account with realm-management manage-users, view-users, query-users, view-realm
#     (view-realm is needed to list a realm role's members)
#     (the companion app manages users through Keycloak's admin API with it)
#   - the realm sends mail through Mailpit (mailpit:1025); swap for Resend later by changing smtpServer
#   - password reset is allowed
#   - the user profile has username and email only (keycloak-config/dnd-user-profile.json)
#   - the `email` scope puts email_verified into ID and access tokens (the app stores only confirmed addresses)
#   - people make their own account on the sign-in page: the email must be confirmed, passwords are checked when
#     set (10 characters, not the user name or email), brute-force protection on. The accounts that exist before
#     this is first switched on were made by an admin: their email is marked as confirmed, once.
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

# email_verified needs the user-property mapper; the attribute mapper of the first import emits nothing.
scope_id=$($kc get client-scopes -r Dnd --fields id,name --format csv --noquotes | grep ',email$' | cut -d, -f1)
mappers=$($kc get "client-scopes/$scope_id/protocol-mappers/models" -r Dnd --fields id,name,protocolMapper --format csv --noquotes)
if ! grep -q ',emailVerified,oidc-usermodel-property-mapper$' <<<"$mappers"; then
  old=$(grep ',emailVerified,' <<<"$mappers" | cut -d, -f1 || true)
  if [ -n "$old" ]; then $kc delete "client-scopes/$scope_id/protocol-mappers/models/$old" -r Dnd; fi
  $kc create "client-scopes/$scope_id/protocol-mappers/models" -r Dnd \
    -s name=emailVerified -s protocol=openid-connect -s protocolMapper=oidc-usermodel-property-mapper \
    -s 'config."user.attribute"=emailVerified' -s 'config."claim.name"=email_verified' \
    -s 'config."jsonType.label"=boolean' -s 'config."id.token.claim"=true' \
    -s 'config."access.token.claim"=true' -s 'config."userinfo.token.claim"=true'
fi

# Only while neither switch is on: after that an unconfirmed account may be one somebody made themselves.
# Done while only an admin can change an email, and confirmation goes on before the profile below lets people edit
# theirs: otherwise an address somebody just typed could be marked too. A failure here can simply be run again.
realm=$($kc get realms/Dnd --fields verifyEmail,registrationAllowed </dev/null)
if grep -q '"verifyEmail" : false' <<<"$realm" && grep -q '"registrationAllowed" : false' <<<"$realm"; then
  ids=$($kc get users -r Dnd -q max=100000 --fields id --format csv --noquotes </dev/null)
  total=0 marked=0 without=0
  for id in $ids; do
    user=$($kc get "users/$id" -r Dnd </dev/null)
    total=$((total + 1))
    if ! grep -q '"email" : "' <<<"$user"; then
      without=$((without + 1))
    elif grep -q '"emailVerified" : false' <<<"$user"; then
      $kc update "users/$id" -r Dnd -s emailVerified=true </dev/null >/dev/null
      marked=$((marked + 1))
    fi
  done
  echo "Existing accounts: $total; email now marked confirmed: $marked; without an email (asked for one at next sign-in): $without."
else
  echo "Existing accounts left as they are (own accounts or email confirmation already on)."
fi
$kc update realms/Dnd -s verifyEmail=true </dev/null
IN_CONTAINER

# The user profile goes in on stdin (-f -), so nothing is copied into the container.
docker exec -i "$container" bash -c '
set -euo pipefail
kc=/opt/keycloak/bin/kcadm.sh
$kc config credentials --server http://localhost:8080 --realm master \
  --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null
$kc update users/profile -r Dnd -f -' <"$profile"

# Own accounts, last: the confirmation and the profile are in place by now.
docker exec -i "$container" bash -s <<'IN_CONTAINER'
set -euo pipefail
kc=/opt/keycloak/bin/kcadm.sh
$kc config credentials --server http://localhost:8080 --realm master \
  --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" </dev/null >/dev/null

$kc update realms/Dnd \
  -s registrationAllowed=true -s bruteForceProtected=true \
  -s 'passwordPolicy=length(10) and notUsername(undefined) and notEmail(undefined)' \
  -s 'attributes."actionTokenGeneratedByUserLifespan.verify-email"=3600' </dev/null
IN_CONTAINER

echo "Dnd realm: dnd-web service account + realm-management roles, SMTP -> mailpit:1025, reset password on, client URIs incl. dnd.pcc.localhost, dnd theme, username+email profile, own accounts with confirmed email."
