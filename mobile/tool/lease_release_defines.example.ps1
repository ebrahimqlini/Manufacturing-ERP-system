# Lease trust defines for a production Flutter build.
#
# EXAMPLE ONLY. Copy to lease_release_defines.ps1, fill the two placeholders
# with deployment values, review, then:
#
#   . .\tool\lease_release_defines.ps1
#   flutter build apk --release @leaseDefines
#
# The issuer, public key, SHA-256 pin and KID below are public values (already
# verified against the active signing key), not secrets. Never add private key
# material here.
$leaseDefines = @(
    '--dart-define=LEASE_ISSUER=manufacturing-erp-license-server',
    '--dart-define=LEASE_SERVER_URL=https://paperfactory-license.shares.zrok.io',
    '--dart-define=SERVER_PUBLIC_KEY_PEM=-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEAybg615WO2qG15dAi2chIdUFAVz0nqx+7fsMUAAfPZfw=\n-----END PUBLIC KEY-----',
    '--dart-define=SERVER_PUBLIC_KEY_SHA256=35c09f37151d7168ba17ae35dbbbed07aacc0dbf10b9365c5d2be2d7291fa64f',
    '--dart-define=LEASE_SERVER_KEY_ID=ed25519:35c09f37151d7168ba17ae35dbbbed07'
)
