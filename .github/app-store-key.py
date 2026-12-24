"""Writes the App Store Connect key from the secrets to a file; with "check" also asks Apple whether it works.

usage: app-store-key.py FILE [check]
Reads KEY, KEY_ID and ISSUER from the environment and never prints them.
"""
import base64, json, os, re, subprocess, sys, textwrap, time, urllib.error, urllib.parse, urllib.request

APP = "com.mateuszbirecki.Fiuuu"


def stop(reason):
    sys.exit(f"::error::{reason}")


def openssl(*arguments, data=None):
    return subprocess.run(["openssl", *arguments], input=data, capture_output=True)


# A pasted key can lose its line breaks or have something after it, such as a second copy. OpenSSL reads
# the first key and skips the rest, but Xcode refuses the file, so OpenSSL writes that one key out again.
text = os.environ["KEY"].replace("\\n", "\n")
framed = re.search(r"-----BEGIN [A-Z ]+-----(.*?)(?:-----|$)", text, re.S)
body = re.sub(r"\s", "", framed[1] if framed else text)
pasted = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(textwrap.wrap(body, 64)) + "\n-----END PRIVATE KEY-----\n"
clean = openssl("pkcs8", "-topk8", "-nocrypt", data=pasted.encode())
if clean.returncode or not clean.stdout.startswith(b"-----BEGIN PRIVATE KEY-----"):
    stop("APPLE_API_KEY_P8 is not a private key. Paste the whole text of the AuthKey_….p8 file.")
path = sys.argv[1]
with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "wb") as file:
    file.write(clean.stdout)
if sys.argv[2:] != ["check"]:
    sys.exit()

if not re.fullmatch(r"[A-Z0-9]{10}", os.environ["KEY_ID"].strip()):
    stop("APPLE_API_KEY has to be the key ID: 10 letters and digits, the same as in the name of the .p8 file.")
if not re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", os.environ["ISSUER"].strip()):
    stop("APPLE_API_ISSUER has to be the issuer ID from the page with the keys (Team Keys).")
if not re.fullmatch(r"[A-Z0-9]{10}", os.environ["TEAM"].strip()):
    stop("APPLE_TEAM_ID has to be the team ID: 10 letters and digits.")


def encode(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


now = int(time.time())
head = {"alg": "ES256", "kid": os.environ["KEY_ID"].strip(), "typ": "JWT"}
claims = {"iss": os.environ["ISSUER"].strip(), "iat": now, "exp": now + 300, "aud": "appstoreconnect-v1"}
signed = encode(json.dumps(head).encode()) + b"." + encode(json.dumps(claims).encode())
der = openssl("dgst", "-sha256", "-sign", path, data=signed).stdout
# Two numbers in DER; a token wants them as 32 bytes each.
r_end = 4 + der[3]
r, s = der[4:r_end], der[r_end + 2:]
token = signed + b"." + encode(b"".join(int.from_bytes(n, "big").to_bytes(32, "big") for n in (r, s)))


def ask(what, **query):
    address = f"https://api.appstoreconnect.apple.com/v1/{what}?" + urllib.parse.urlencode(query)
    request = urllib.request.Request(address, headers={"Authorization": "Bearer " + token.decode()})
    try:
        return json.load(urllib.request.urlopen(request, timeout=30))["data"]
    except urllib.error.HTTPError as error:
        if error.code == 401:
            stop("Apple does not accept the key. The key ID, issuer ID and .p8 file have to belong to the same team key.")
        stop(f"Apple answered {error.code} to {what}. The key may need the Admin role, or an agreement waits to be accepted.")


found = {item["attributes"]["identifier"]: item["id"] for item in ask("bundleIds", **{"filter[identifier]": APP, "limit": 200})}
for name, needed in ((APP, {"APP_GROUPS", "ICLOUD"}), (APP + ".Share", {"APP_GROUPS"})):
    if name not in found:
        stop(f"{name} is not registered under Identifiers.")
    missing = needed - {item["attributes"]["capabilityType"] for item in ask(f"bundleIds/{found[name]}/bundleIdCapabilities")}
    if missing:
        print(f"::warning::{name} has no {', '.join(sorted(missing))} under Identifiers. Xcode will try to add it.")
if not any(item["attributes"]["bundleId"] == APP for item in ask("apps", **{"filter[bundleId]": APP})):
    stop(f"There is no app with the bundle ID {APP} in App Store Connect yet (Apps, New App).")
print("The key works, and the app is there.")
