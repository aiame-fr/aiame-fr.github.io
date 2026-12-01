#!/usr/bin/env bash
# Harnais de mutation pour garde_fous.sh — applique PRATIQUE-PROUVER-LE-GARDE-FOU.md
# à garde_fous.sh lui-même.
#
# Chaque contrôle du script (GF-1, GF-2, GF-3) affirme une ABSENCE. Une telle
# affirmation passe au vert pour deux raisons indiscernables : la propriété
# tient, ou le contrôle est inopérant. Ce harnais lève l'ambiguïté — il
# fabrique la violation et exige que le script la voie.
#
# Chaque cas est donc doublé : un arbre FAUTIF qui doit échouer, et un arbre
# PROPRE qui doit passer. Un garde-fou qui hurle toujours ne vaut pas mieux
# qu'un garde-fou muet : les deux sont ignorés au bout d'une semaine.
#
#   ./garde-fous/test_garde_fous.sh
#
# Sortie 0 = les garde-fous sont prouvés. Sortie 1 = au moins un ne sait pas
# faire son travail.

set -uo pipefail  # PAS -e : on lance délibérément des commandes qui échouent

# Lavage GIT_* -- OBLIGATOIRE avant tout `git init`/`git add` sur un arbre
# jetable. git EXPORTE GIT_DIR/GIT_WORK_TREE/GIT_INDEX_FILE/GIT_PREFIX vers
# l'environnement d'un hook qu'il invoque lui-même (pre-push réel, pas un
# lancement à la main) ; hérité, GIT_DIR gagne contre `-C`/`cd` pour TOUT
# sous-processus git. Sans lavage, `arbre()` ci-dessous ne crée PAS un dépôt
# isolé dans $ATELIER : il réinitialise le VRAI dépôt (met `core.bare=true`
# dessus) — corruption vue en direct le 2026-08-27 (aiame-optaplanner PUIS
# aiame-red, toutes deux depuis un worktree lié, poussées pour de vrai — un
# lancement à la main du script ne reproduit pas, car GIT_DIR n'est alors pas
# exporté). Reproduit et corrigé en laboratoire isolé avant ce commit :
# sans lavage → core.bare=true sur le dépôt principal ; avec → sain, `git
# status` vert. Même classe de bug déjà documentée côté Elzéard
# (reference_test_git_doit_laver_env_git.md, incident elzeard-cockpit du
# 2026-08-08) — jamais porté ici avant aujourd'hui.
for _var in $(env | grep -oE '^GIT_[A-Z_]+' || true); do unset "$_var"; done

RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GF="$RACINE/garde_fous.sh"
ATELIER="$(mktemp -d)"
trap 'rm -rf "$ATELIER"' EXIT

ECHECS=0
CAS=0

# --- utilitaires -------------------------------------------------------------

# arbre <nom> : crée un dépôt git jetable (GF-2 lit `git ls-files` dans le CWD,
# pas dans SRC — le harnais doit donc s'exécuter DANS l'arbre testé).
arbre() {
  local chemin="$ATELIER/$1"
  mkdir -p "$chemin/src"
  git -C "$chemin" init -q
  printf 'print("hello")\n' > "$chemin/src/app.py"
  printf 'export const x = "sobre";\n' > "$chemin/src/ui.ts"
  echo "$chemin"
}

# lancer <arbre> [deps...] -> imprime la sortie, retourne le code du script
lancer() {
  local chemin="$1"; shift
  ( cd "$chemin" && git add -A >/dev/null 2>&1; bash "$GF" "$chemin/src" "$@" 2>&1 )
}

# verifier <intitulé> <code attendu> <motif attendu> <arbre> [deps...]
verifier() {
  local intitule="$1" code_attendu="$2" motif="$3" chemin="$4"; shift 4
  CAS=$((CAS + 1))
  local sortie code
  sortie="$(lancer "$chemin" "$@")"; code=$?

  local souci=""
  [ "$code" = "$code_attendu" ] || souci="code $code (attendu $code_attendu)"
  grep -qE "$motif" <<< "$sortie" || souci="$souci ; motif « $motif » absent"

  if [ -n "$souci" ]; then
    ECHECS=$((ECHECS + 1))
    printf '  ÉCHEC  %s\n         %s\n' "$intitule" "$souci"
    sed 's/^/         | /' <<< "$sortie"
  else
    printf '  ok     %s\n' "$intitule"
  fi
}

echo "== Harnais de mutation — garde_fous.sh =="

# --- témoin : sans mutation, tout doit passer --------------------------------
# Sans ce cas, un script qui échoue toujours passerait tous les tests suivants.
PROPRE="$(arbre propre)"
verifier "témoin : arbre propre → succès" 0 "OK: no frontier provider" "$PROPRE"

# --- GF-1 frontier en exécution (bloquant) -----------------------------------
FRONTIER_PY="$(arbre gf1_py)"
printf 'from openai import OpenAI\n' >> "$FRONTIER_PY/src/app.py"
verifier "GF-1 : import openai dans le runtime → échec" \
  1 "VIOLATION: frontier provider referenced" "$FRONTIER_PY"

FRONTIER_TS="$(arbre gf1_ts)"
printf 'import Anthropic from "anthropic";\n' >> "$FRONTIER_TS/src/ui.ts"
verifier "GF-1 : import anthropic en TypeScript → échec" \
  1 "VIOLATION: frontier provider referenced" "$FRONTIER_TS"

FRONTIER_URL="$(arbre gf1_url)"
printf 'const u = "https://api.openai.com/v1";\n' >> "$FRONTIER_URL/src/ui.ts"
verifier "GF-1 : URL api.openai.com en dur → échec" \
  1 "VIOLATION: frontier provider referenced" "$FRONTIER_URL"

FRONTIER_DEP="$(arbre gf1_dep)"
printf 'openai==1.2.0\n' > "$FRONTIER_DEP/requirements.txt"
verifier "GF-1 : dépendance openai déclarée → échec" \
  1 "VIOLATION: frontier dependency declared" "$FRONTIER_DEP" \
  "$FRONTIER_DEP/requirements.txt"

# Contre-épreuve : le mot « openai » hors runtime et hors deps ne doit PAS
# déclencher. Un garde-fou qui prend la doc pour du code est inutilisable.
FRONTIER_DOC="$(arbre gf1_doc)"
printf 'Nous refusons openai et anthropic en exécution.\n' > "$FRONTIER_DOC/DOCTRINE.md"
verifier "GF-1 : « openai » dans un .md → pas de violation" \
  0 "OK: no frontier provider" "$FRONTIER_DOC"

# Portée élargie le 2026-10-12 : chaque ajout a son arbre fautif ET sa contre-épreuve.
V="VIOLATION: frontier provider referenced"
cas_gf1() {  # cas_gf1 <nom> <fichier relatif à src> <contenu> <intitulé>
  local t; t="$(arbre "$1")"; mkdir -p "$(dirname "$t/src/$2")"
  printf '%s\n' "$3" > "$t/src/$2"
  verifier "GF-1 : $4 → échec" 1 "$V" "$t"
}
cas_gf1 gf1_lc    llm.py          'from langchain_openai import ChatOpenAI'        "bibliothèque intermédiaire langchain_openai"
cas_gf1 gf1_lc2   llm.py          'import langchain_anthropic'                      "langchain_anthropic"
cas_gf1 gf1_lc3   llm.py          'from langchain_google_genai import X'            "langchain_google_genai"
cas_gf1 gf1_gg    llm.py          'import google.generativeai as genai'             "google.generativeai"
cas_gf1 gf1_js    ui.js           'import Anthropic from "@anthropic-ai/sdk";'      "@anthropic-ai/sdk dans un .js"
cas_gf1 gf1_mjs   ui.mjs          'import { GoogleGenerativeAI } from "@google/generative-ai";' "@google/generative-ai dans un .mjs"
cas_gf1 gf1_genai ui.cjs          'const g = require("@google/genai");'             "@google/genai dans un .cjs"
cas_gf1 gf1_jsx   ui.jsx          'import O from "@anthropic-ai/sdk";'              "@anthropic-ai/sdk dans un .jsx"
cas_gf1 gf1_npm1  ui.js           "import X from 'openai';"                         "spécifieur npm 'openai' entre guillemets simples (identifiant X)"
cas_gf1 gf1_npm2  ui.cjs          'const o = require("openai");'                    "require(\"openai\")"
cas_gf1 gf1_npm3  ui.mjs          'const m = await import("openai");'               "import(\"openai\") dynamique"
cas_gf1 gf1_yml   conf.yml        'base_url: https://api.anthropic.com/v1'          "URL api.anthropic.com dans un .yml"
cas_gf1 gf1_yaml  conf.yaml       'url: https://api.openai.com/v1'                  "URL api.openai.com dans un .yaml"
cas_gf1 gf1_j2    conf.yml.j2     'endpoint: https://api.openai.com/v1'             "URL api.openai.com dans un gabarit .j2"

PKG_DEP="$(arbre gf1_pkg)"
printf '{\n  "dependencies": {\n    "@anthropic-ai/sdk": "^0.30.0"\n  }\n}\n' > "$PKG_DEP/package.json"
verifier "GF-1 : @anthropic-ai/sdk déclaré dans package.json → échec" \
  1 "VIOLATION: frontier dependency declared" "$PKG_DEP" "$PKG_DEP/package.json"

PKG_GG="$(arbre gf1_pkg_gg)"
printf '{\n  "dependencies": {\n    "@google/generative-ai": "^0.2.0"\n  }\n}\n' > "$PKG_GG/package.json"
verifier "GF-1 : @google/generative-ai déclaré dans package.json → échec" \
  1 "VIOLATION: frontier dependency declared" "$PKG_GG" "$PKG_GG/package.json"

REQ_LC="$(arbre gf1_req_lc)"
printf 'fastapi==0.110\nlangchain-openai==0.1.0\n' > "$REQ_LC/requirements.txt"
verifier "GF-1 : langchain-openai déclaré dans requirements → échec" \
  1 "VIOLATION: frontier dependency declared" "$REQ_LC" "$REQ_LC/requirements.txt"

REQ_PREFIXE="$(arbre gf1_req_prefixe)"
printf 'openai-agents==0.1\n' > "$REQ_PREFIXE/requirements.txt"
verifier "GF-1 : openai-agents (préfixe) déclaré → échec, comme avant l'élargissement" \
  1 "VIOLATION: frontier dependency declared" "$REQ_PREFIXE" "$REQ_PREFIXE/requirements.txt"

# Contre-épreuves : l'élargissement ne doit PAS lire ce qui n'est pas du code,
# ni confondre un voisin de nom avec un fournisseur frontière.
SAIN="$(arbre gf1_voisins)"
printf 'from langchain_community.vectorstores import FAISS\nfrom langchain_core.documents import Document\n' > "$SAIN/src/rag.py"
printf 'import { map } from "@google/maps";\nimport x from "@anthropic-labs-foo";\n' > "$SAIN/src/ui.js"
printf 'image: ghcr.io/aiame/app:1\n' > "$SAIN/src/conf.yml"
verifier "GF-1 : langchain_community/core, @google/maps, YAML sobre → pas de violation" \
  0 "OK: no frontier provider" "$SAIN"

NPM_VOISIN="$(arbre gf1_npm_voisin)"
printf 'import a from "openai-compatible-shim";\nimport b from "./openai.js";\n' > "$NPM_VOISIN/src/ui.js"
verifier "GF-1 : \"openai-compatible-shim\" et ./openai.js (voisins de nom) → pas de violation" \
  0 "OK: no frontier provider" "$NPM_VOISIN"

HTML_PROSE="$(arbre gf1_html)"
printf '<dd>aucun import openai/anthropic/gemini dans le code</dd>\n' > "$HTML_PROSE/src/page.html"
verifier "GF-1 : « import openai » en prose dans un .html → pas de violation" \
  0 "OK: no frontier provider" "$HTML_PROSE"

DEP_JS_SDK="$(arbre gf1_dep_js_sdk)"
mkdir -p "$DEP_JS_SDK/src/node_modules/@anthropic-ai/sdk"
printf 'import Anthropic from "@anthropic-ai/sdk";\n' > "$DEP_JS_SDK/src/node_modules/@anthropic-ai/sdk/index.js"
verifier "GF-1 : @anthropic-ai/sdk sous node_modules/ (.js) → pas de violation" \
  0 "OK: no frontier provider" "$DEP_JS_SDK"

PKG_SAIN="$(arbre gf1_pkg_sain)"
printf '{\n  "dependencies": {\n    "react": "^18",\n    "@google/maps": "^1"\n  }\n}\n' > "$PKG_SAIN/package.json"
verifier "GF-1 : package.json sans fournisseur frontière → pas de violation" \
  0 "OK: no frontier provider" "$PKG_SAIN" "$PKG_SAIN/package.json"

# --- GF-2 secrets dans l'arbre (bloquant) ------------------------------------
SECRET="$(arbre gf2)"
printf 'TOKEN=abc\n' > "$SECRET/.env"
verifier "GF-2 : .env suivi par git → échec" \
  1 "VIOLATION: .env file tracked" "$SECRET"

SECRET_SUFFIXE="$(arbre gf2_suffixe)"
printf 'TOKEN=abc\n' > "$SECRET_SUFFIXE/.env.production"
verifier "GF-2 : .env.production suivi → échec" \
  1 "VIOLATION: .env file tracked" "$SECRET_SUFFIXE"

# Contre-épreuve : l'exemption `.example` doit exempter, et rien de plus.
EXEMPLE="$(arbre gf2_exemple)"
printf 'TOKEN=\n' > "$EXEMPLE/.env.example"
verifier "GF-2 : .env.example suivi → pas de violation" \
  0 "OK: no tracked .env" "$EXEMPLE"

# --- GF-3 discours non mesuré (avertissement seulement) ----------------------
# Le contrat de GF-3 est d'AVERTIR sans bloquer. Les deux moitiés comptent :
# qu'il voie la formulation, et qu'il ne fasse pas échouer la sortie.
DISCOURS="$(arbre gf3)"
printf 'const t = "analyse en temps réel";\n' >> "$DISCOURS/src/ui.ts"
verifier "GF-3 : « temps réel » non mesuré → avertit" \
  0 "WARN: unmeasured-claim wording" "$DISCOURS"
verifier "GF-3 : ... et n'échoue pas (avertissement seul)" \
  0 "OK: no tracked .env" "$DISCOURS"

verifier "GF-3 : arbre sobre → pas d'avertissement" \
  0 "OK: no banned wording" "$PROPRE"

# --- GF-4 frontière MCP Elzéard (bloquant, ADR-PC-023) -----------------------
verifier "témoin : arbre propre → GF-4 ok aussi" \
  0 "OK: no Elzeard tenant credential" "$PROPRE"

MCP_CRED="$(arbre gf4_cred)"
printf 'const key = "pck_a1b2c3d4_9f8e7d6c5b4a39281706f5e4d3c2b1a";\n' >> "$MCP_CRED/src/ui.ts"
verifier "GF-4 : clé pck_<réelle>_<réelle> → échec" \
  1 "VIOLATION: Elzeard tenant credential" "$MCP_CRED"

MCP_REG="$(arbre gf4_reg)"
printf '{"mcpServers": {"elz-core": {"command": "x"}}}\n' > "$MCP_REG/src/config.json"
verifier "GF-4 : clé mcpServers dans un .json → échec" \
  1 "VIOLATION: Elzeard tenant credential" "$MCP_REG"

MCP_FILE="$(arbre gf4_file)"
printf '{}\n' > "$MCP_FILE/src/.mcp.json"
verifier "GF-4 : .mcp.json suivi → échec" \
  1 "VIOLATION: .mcp.json tracked" "$MCP_FILE"

# Contre-épreuve 1 : le placeholder de doctrine, tel qu'écrit en prose, ne doit
# PAS déclencher — sinon le garde-fou hurle sur sa propre documentation (la
# leçon « vérifier la structure, pas la sous-chaîne »).
MCP_PLACEHOLDER="$(arbre gf4_placeholder)"
printf '// voir pck_<lookup_id>_<secret> dans l ADR-PC-023\n' >> "$MCP_PLACEHOLDER/src/ui.ts"
verifier "GF-4 : placeholder pck_<lookup_id>_<secret> → pas de violation" \
  0 "OK: no Elzeard tenant credential" "$MCP_PLACEHOLDER"

# Contre-épreuve 2 : mention en doc (.md, hors extensions scannées) ne doit
# pas déclencher non plus — même logique que la contre-épreuve GF-1.
MCP_DOC="$(arbre gf4_doc)"
printf 'La clé pck_a1b2c3d4_9f8e7d6c5b4a39281706f5e4d3c2b1a ne doit jamais sortir de product-core.\n' \
  > "$MCP_DOC/DOCTRINE.md"
verifier "GF-4 : clé réaliste dans un .md → pas de violation" \
  0 "OK: no Elzeard tenant credential" "$MCP_DOC"

# --- GF-5 frontière collecte-tierce (bloquant) -------------------------------
verifier "témoin : arbre propre → GF-5 ok aussi" \
  0 "OK: no third-party fetch" "$PROPRE"

# Trois mutations distinctes pour trois modes de violation, comme prescrit par
# PRATIQUE-PROUVER-LE-GARDE-FOU.md §2 — pas une seule mutation combinée.
GF5_NOROBOTS="$(arbre gf5_norobots)"
printf 'requests.get("https://eshop.wurth.fr/catalogue")\ntime.sleep(2)\n' >> "$GF5_NOROBOTS/src/app.py"
printf -- '- eshop.wurth.fr\n' > "$GF5_NOROBOTS/SOURCES.md"
verifier "GF-5 : fetch externe sans mention robots.txt → échec" \
  1 "VIOLATION: .* sans mention de robots.txt" "$GF5_NOROBOTS"

GF5_NORATELIMIT="$(arbre gf5_noratelimit)"
printf '# robots.txt verifie manuellement\nrequests.get("https://eshop.wurth.fr/catalogue")\n' >> "$GF5_NORATELIMIT/src/app.py"
printf -- '- eshop.wurth.fr\n' > "$GF5_NORATELIMIT/SOURCES.md"
verifier "GF-5 : fetch externe sans limite de débit → échec" \
  1 "VIOLATION: .* sans limite de débit" "$GF5_NORATELIMIT"

GF5_NOMANIFESTE="$(arbre gf5_nomanifeste)"
printf '# robots.txt verifie\nrequests.get("https://eshop.wurth.fr/catalogue")\ntime.sleep(2)\n' >> "$GF5_NOMANIFESTE/src/app.py"
verifier "GF-5 : fetch externe, aucun SOURCES.md dans le dépôt → échec" \
  1 "VIOLATION: .* aucun SOURCES.md" "$GF5_NOMANIFESTE"

GF5_MANIFESTE_INCOMPLET="$(arbre gf5_manifeste_incomplet)"
printf '# robots.txt verifie\nrequests.get("https://eshop.wurth.fr/catalogue")\ntime.sleep(2)\n' >> "$GF5_MANIFESTE_INCOMPLET/src/app.py"
printf -- '- un-autre-domaine.example.com\n' > "$GF5_MANIFESTE_INCOMPLET/SOURCES.md"
verifier "GF-5 : SOURCES.md existe mais ne nomme pas le domaine cité → échec" \
  1 "VIOLATION: domaine eshop.wurth.fr .* absent de" "$GF5_MANIFESTE_INCOMPLET"

# Trouvé en direct le 2026-10-02 sur aiame-workspace : un dépôt frère est
# PHYSIQUEMENT à côté du dépôt scanné (rule 3 — ignoré par git, pas absent du
# disque), chacun avec son propre SOURCES.md au même niveau. `find . -maxdepth
# 2` sans frontière de dépôt choisissait un manifeste ARBITRAIRE (ordre du
# disque, non stable) -- a bloqué tout push, le domaine réel étant déclaré
# dans LE BON manifeste, jamais lu. Deux cas : (a) le bon manifeste existe et
# déclare le domaine → doit passer MÊME SI un frère a son propre SOURCES.md
# à côté ; (b) le dépôt scanné n'a PAS de manifeste → doit toujours échouer,
# jamais emprunter celui d'un frère même s'il nomme le même domaine.
GF5_FRERE_OK="$(arbre gf5_frere_ok)"
printf '# robots.txt verifie\nrequests.get("https://eshop.wurth.fr/catalogue")\ntime.sleep(2)\n' >> "$GF5_FRERE_OK/src/app.py"
printf -- '- eshop.wurth.fr\n' > "$GF5_FRERE_OK/SOURCES.md"
mkdir -p "$GF5_FRERE_OK/frere-adjacent"
git -C "$GF5_FRERE_OK/frere-adjacent" init -q
printf -- '- un-domaine-sans-rapport.example.com\n' > "$GF5_FRERE_OK/frere-adjacent/SOURCES.md"
verifier "GF-5 : SOURCES.md correct présent, un dépôt frère adjacent a le SIEN → pas de violation" \
  0 "OK: no third-party fetch" "$GF5_FRERE_OK"

GF5_FRERE_SEUL="$(arbre gf5_frere_seul)"
printf '# robots.txt verifie\nrequests.get("https://eshop.wurth.fr/catalogue")\ntime.sleep(2)\n' >> "$GF5_FRERE_SEUL/src/app.py"
mkdir -p "$GF5_FRERE_SEUL/frere-adjacent"
git -C "$GF5_FRERE_SEUL/frere-adjacent" init -q
printf -- '- eshop.wurth.fr\n' > "$GF5_FRERE_SEUL/frere-adjacent/SOURCES.md"
verifier "GF-5 : AUCUN SOURCES.md dans ce dépôt, seulement chez un frère adjacent → échec, jamais emprunté" \
  1 "VIOLATION: .* aucun SOURCES.md" "$GF5_FRERE_SEUL"

# Contre-épreuve : les trois conditions réunies doivent passer.
GF5_COMPLET="$(arbre gf5_complet)"
printf '# robots.txt verifie le 2026-08-24\nrequests.get("https://eshop.wurth.fr/catalogue")\ntime.sleep(2)\n' >> "$GF5_COMPLET/src/app.py"
printf -- '- eshop.wurth.fr : revue ToS en attente\n' > "$GF5_COMPLET/SOURCES.md"
verifier "GF-5 : robots + limite de débit + SOURCES.md complet → pas de violation" \
  0 "OK: no third-party fetch" "$GF5_COMPLET"

# Contre-épreuve : un domaine interne (*.aiame.fr) n'a pas besoin de
# SOURCES.md — l'exemption doit exempter, et rien de plus (même discipline
# que le contre-exemple `.env.example` de GF-2).
GF5_INTERNE="$(arbre gf5_interne)"
printf 'requests.get("https://sov.services.aiame.fr/api/v1/health")\n' >> "$GF5_INTERNE/src/app.py"
verifier "GF-5 : appel interne *.aiame.fr, sans robots/manifeste → pas de violation" \
  0 "OK: no third-party fetch" "$GF5_INTERNE"

# Le domaine NU compte autant que ses sous-domaines. Trouvé le 2026-09-06 en
# resynchronisant aiame-fin : `https://aiame.fr/merci` (l'URL de retour de nos
# propres paiements) était traité comme un domaine TIERS, parce que le filtre
# exigeait un point devant. Nous aurait forcés à déclarer notre propre site
# dans un manifeste de sources tierces — un faux étiquetage, exactement ce que
# GF-5 existe pour empêcher.
GF5_INTERNE_NU="$(arbre gf5_interne_nu)"
printf 'SUCCESS = "https://aiame.fr/merci"\nrequests.get(SUCCESS)\n' >> "$GF5_INTERNE_NU/src/app.py"
verifier "GF-5 : domaine NU aiame.fr (sans sous-domaine) → pas de violation" \
  0 "OK: no third-party fetch" "$GF5_INTERNE_NU"

# Et l'exemption ne doit pas déborder sur un domaine qui se TERMINE par notre
# nom sans être à nous : `notaiame.fr` et `aiame.fr.evil.com` restent tiers.
GF5_VOISIN="$(arbre gf5_voisin)"
printf 'requests.get("https://notaiame.fr/collecte")\n' >> "$GF5_VOISIN/src/app.py"
verifier "GF-5 : domaine voisin notaiame.fr → toujours violation" \
  1 "VIOLATION: .*sans mention de robots" "$GF5_VOISIN"

# Contre-épreuve : mention en doc (.md, hors extensions scannées) ne doit pas
# déclencher — même logique que la contre-épreuve GF-1/GF-4.
GF5_DOC="$(arbre gf5_doc)"
printf 'Le connecteur Würth (eshop.wurth.fr) est planifié pour le trimestre suivant.\n' \
  > "$GF5_DOC/NOTES.md"
verifier "GF-5 : domaine externe mentionné dans un .md → pas de violation" \
  0 "OK: no third-party fetch" "$GF5_DOC"

# --- GF-5 : formes DÉCLARATIVES et élargissement du filtre (21/09) -----------
# Incident réel, pas un exemple plausible : `aiame-services` servait en
# PRODUCTION un `@import url("https://fonts.googleapis.com/...")` en première
# ligne de son bundle CSS. GF-5 ne le voyait pas — non parce que son motif
# était trop étroit, mais parce qu'un `.css` n'était JAMAIS ouvert. Les cinq cas
# ci-dessous couvrent des modes distincts, jamais une mutation combinée.

# (1) Le défaut exact, reproduit tel qu'il était en production.
GF5_CSS="$(arbre gf5_css_import)"
printf '@import url("https://fonts.googleapis.com/css2?family=Syne&display=swap");\nbody { margin: 0; }\n' \
  > "$GF5_CSS/src/globals.css"
verifier "GF-5 : @import CSS vers un domaine externe, aucun SOURCES.md → échec" \
  1 "VIOLATION: .* aucun SOURCES.md" "$GF5_CSS"

# (2) Contre-épreuve DÉCISIVE : déclaré en SOURCES.md, ça passe — et SANS
# exiger robots.txt ni limite de débit, qui n'ont aucun sens pour une feuille
# de style. Un garde-fou qui refuserait aussi la forme légitime ne serait pas
# plus sûr, il serait inutilisable.
GF5_CSS_OK="$(arbre gf5_css_declare)"
printf '@import url("https://fonts.googleapis.com/css2?family=Syne&display=swap");\n' \
  > "$GF5_CSS_OK/src/globals.css"
printf -- '- fonts.googleapis.com : polices, chargement navigateur\n' > "$GF5_CSS_OK/SOURCES.md"
verifier "GF-5 : @import CSS déclaré en SOURCES.md → pas de violation, sans exiger robots/débit" \
  0 "OK: no third-party fetch" "$GF5_CSS_OK"

# (3) Même angle mort en HTML : <link href> et <script src> sont exécutés par
# le navigateur sans qu'aucun code ne les appelle.
GF5_HTML="$(arbre gf5_html_link)"
printf '<link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/pkg/style.css">\n' \
  > "$GF5_HTML/src/index.html"
verifier "GF-5 : <link href> externe en HTML, aucun SOURCES.md → échec" \
  1 "VIOLATION: .* aucun SOURCES.md" "$GF5_HTML"

# (4) Contre-épreuve : la précision du motif. Un `url()` LOCAL ne déclenche
# rien — les motifs déclaratifs exigent `https?://` dans la construction
# elle-même. Sans ce cas, on ne saurait pas distinguer « GF-5 attrape le bon
# fichier » de « GF-5 attrape tous les CSS ».
GF5_CSS_LOCAL="$(arbre gf5_css_local)"
printf 'body { background: url(/images/fond.svg); }\n@font-face { src: url("./polices/syne.woff2"); }\n' \
  > "$GF5_CSS_LOCAL/src/globals.css"
verifier "GF-5 : url() local dans un CSS → pas de violation" \
  0 "OK: no third-party fetch" "$GF5_CSS_LOCAL"

# (5) Contre-épreuve trouvée EN MESURANT, pas imaginée : le motif déclaratif ne
# doit tourner que sur .css/.html. `aiame-rag` porte une fixture Atom XML dans
# un test Python, contenant `<link href="http://arxiv.org/...">` — de la
# DONNÉE, pas un document que le navigateur rend. Le premier jet de ce
# correctif passait le motif déclaratif à tous les types et le signalait :
# faux positif immédiat. Ce cas est ce qui empêche la régression de revenir.
GF5_LINK_DATA="$(arbre gf5_link_dans_donnee)"
printf 'FLUX = """<entry><link href="http://export.arxiv.org/abs/2301.1"/></entry>"""\n' \
  >> "$GF5_LINK_DATA/src/app.py"
verifier "GF-5 : <link href> dans une fixture XML Python → pas de violation" \
  0 "OK: no third-party fetch" "$GF5_LINK_DATA"

# (6) Et l'inverse : le motif déclaratif DOIT rester aveugle au .js vendoré.
# `aiame-miroir` a fait le bon geste (vendoriser MediaPipe plutôt qu'appeler un
# CDN) ; la colle wasm vendorée contient `fetch(` et des URL de CDN. La scanner
# produisait 22 violations sur du code tiers — punir le dépôt exemplaire.
GF5_VENDOR_JS="$(arbre gf5_vendor_js)"
mkdir -p "$GF5_VENDOR_JS/src/public/wasm"
printf 'var u="https://cdn.jsdelivr.net/npm/pkg/";fetch(u+"m.wasm");\n' \
  > "$GF5_VENDOR_JS/src/public/wasm/glue.js"
verifier "GF-5 : colle .js tierce vendorée → pas de violation (portée assumée)" \
  0 "OK: no third-party fetch" "$GF5_VENDOR_JS"

# --- exclusion des répertoires de dépendances (18/08) ------------------------
# Régression réelle, mordue deux fois le 18/08 dans deux dépôts différents :
# l'intégration OpenAI/Anthropic de sentry_sdk (dépendance TRANSITIVE, jamais
# écrite par nous) vivant sous .venv/ faisait échouer GF-1 sur un arbre par
# ailleurs propre. Le cas ci-dessous reproduit l'incident à l'identique plutôt
# que d'inventer un exemple plus simple — c'est la panne vécue, pas une panne
# plausible.
DEP_PY="$(arbre dep_python)"
mkdir -p "$DEP_PY/src/.venv/lib/python3.12/site-packages/sentry_sdk/integrations"
printf 'from openai.resources.responses import AsyncResponses, Responses\n' \
  > "$DEP_PY/src/.venv/lib/python3.12/site-packages/sentry_sdk/integrations/openai.py"
verifier "GF-1 : import openai réel sous .venv/ (sentry_sdk) → pas de violation" \
  0 "OK: no frontier provider" "$DEP_PY"

DEP_JS="$(arbre dep_js)"
mkdir -p "$DEP_JS/src/node_modules/@anthropic-ai/sdk/dist"
printf 'import Anthropic from "anthropic";\nmodule.exports = Anthropic;\n' \
  > "$DEP_JS/src/node_modules/@anthropic-ai/sdk/dist/index.ts"
verifier "GF-1 : import anthropic sous node_modules/ → pas de violation" \
  0 "OK: no frontier provider" "$DEP_JS"

DEP_RUST="$(arbre dep_rust)"
mkdir -p "$DEP_RUST/src/target/debug/build"
printf '// import openai — genere par cargo, jamais ecrit ici\n' \
  > "$DEP_RUST/src/target/debug/build/openai_stub.rs"
verifier "GF-1 : mention openai sous target/ (build Rust) → pas de violation" \
  0 "OK: no frontier provider" "$DEP_RUST"

# Le cas qui compte vraiment : l'exclusion ne doit PAS avaler une vraie
# violation qui vit à côté d'un répertoire de dépendances exclu. Sans ce test,
# un --exclude-dir trop large (ou mal placé) passerait les mêmes cas ci-dessus
# en rendant GF-1 aveugle partout, pas seulement dans .venv/.
DEP_ET_VRAI="$(arbre dep_et_vrai_violation)"
mkdir -p "$DEP_ET_VRAI/src/.venv/lib/site-packages/sentry_sdk"
printf 'from openai import OpenAI\n' \
  > "$DEP_ET_VRAI/src/.venv/lib/site-packages/sentry_sdk/openai.py"
printf 'from openai import OpenAI  # celui-la est du VRAI code\n' \
  >> "$DEP_ET_VRAI/src/app.py"
verifier "GF-1 : violation réelle toujours détectée à côté d'un .venv/ exclu" \
  1 "VIOLATION: frontier provider referenced" "$DEP_ET_VRAI"

DEP_GF3="$(arbre dep_gf3)"
mkdir -p "$DEP_GF3/src/node_modules/some-lib"
printf 'export const t = "analyse en temps réel";\n' \
  > "$DEP_GF3/src/node_modules/some-lib/index.ts"
verifier "GF-3 : formulation non mesurée sous node_modules/ → pas d'avertissement" \
  0 "OK: no banned wording" "$DEP_GF3"

DEP_GF4="$(arbre dep_gf4)"
mkdir -p "$DEP_GF4/src/.venv/lib/site-packages/some_mcp_client"
printf '{"mcpServers": {"whatever": {}}}\n' \
  > "$DEP_GF4/src/.venv/lib/site-packages/some_mcp_client/config.json"
mkdir -p "$DEP_GF4/src/node_modules"
printf '{}\n' > "$DEP_GF4/src/node_modules/.mcp.json"
verifier "GF-4 : mcpServers + .mcp.json sous des dépendances → pas de violation" \
  0 "OK: no Elzeard tenant credential" "$DEP_GF4"

DEP_GF5="$(arbre dep_gf5)"
mkdir -p "$DEP_GF5/src/node_modules/some-fetch-lib"
printf 'fetch("https://eshop.wurth.fr/catalogue");\n' \
  > "$DEP_GF5/src/node_modules/some-fetch-lib/index.ts"
verifier "GF-5 : fetch externe sous node_modules/ → pas de violation" \
  0 "OK: no third-party fetch" "$DEP_GF5"

# --- GF-5 : domaines réservés RFC 2606 (05/09) --------------------------------
# Un domaine-placeholder dans une fixture de test (example.com/.net/.org, ou
# les TLD .test/.example/.invalid/.localhost) n'est jamais un vrai appel
# réseau. Trouvé en resynchronisant aiame-rag : une fixture citant
# http://example.test/... faisait échouer GF-5 sur un arbre par ailleurs
# propre, sans robots.txt ni SOURCES.md — et pour cause, il n'y a rien à
# scraper.
RFC2606="$(arbre rfc2606)"
printf 'r = requests.get(f"http://example.test/{item_id}")\n' \
  >> "$RFC2606/src/app.py"
verifier "GF-5 : domaine example.test (RFC 2606) → pas de violation" \
  0 "OK: no third-party fetch" "$RFC2606"

RFC2606_ORG="$(arbre rfc2606_org)"
printf 'r = requests.get("https://example.org/spec")\n' \
  >> "$RFC2606_ORG/src/app.py"
verifier "GF-5 : domaine example.org (RFC 2606) → pas de violation" \
  0 "OK: no third-party fetch" "$RFC2606_ORG"

# Contre-épreuve : un domaine qui contient juste "example" en sous-domaine
# n'est PAS le example.com/.org/.net réservé — l'exemption ne doit matcher
# QUE le domaine exact ou les 4 TLD, jamais une sous-chaîne.
RFC2606_FAUX="$(arbre rfc2606_faux)"
printf 'r = requests.get("https://example.evil-tracker.com/pixel")\n' \
  >> "$RFC2606_FAUX/src/app.py"
verifier "GF-5 : « example » en sous-domaine d'un vrai domaine → toujours violation" \
  1 "VIOLATION: .*sans mention de robots" "$RFC2606_FAUX"

# --- GF-5 : API tierce sous contrat, jamais du scraping (05/09) --------------
# Trouvé en resynchronisant aiame-fin : api.stripe.com/api.sumup.com (des API
# de paiement AUTHENTIFIÉES, sous contrat) se faisaient traiter comme du
# contenu public à scraper — exiger un robots.txt ou une "limite de débit
# polie" d'un PSP est un non-sens qui aurait bloqué tout futur intégrateur de
# paiement. Le marqueur lève CES DEUX exigences ; SOURCES.md reste dû, dans
# tous les cas — contre-épreuve juste après.
API_OK="$(arbre api_contractee_ok)"
printf '# GF-5: api-tierce-sous-contrat — PSP authentifié, pas du scraping\nr = requests.post("https://api.stripe.com/v1/charges")\n' \
  >> "$API_OK/src/app.py"
printf 'api.stripe.com — PSP sous contrat (paiement), voir ADR-AF-002\n' \
  > "$API_OK/SOURCES.md"
verifier "GF-5 : API sous contrat + domaine dans SOURCES.md → pas de violation" \
  0 "OK: no third-party fetch" "$API_OK"

# Contre-épreuve : le marqueur ne dispense JAMAIS de nommer le domaine — la
# transparence sur qui on appelle n'est pas négociable, seule l'étiquette
# "scraping" (robots.txt/limite de débit) l'est.
API_SANS_SOURCES="$(arbre api_contractee_sans_sources)"
printf '# GF-5: api-tierce-sous-contrat\nr = requests.post("https://api.stripe.com/v1/charges")\n' \
  >> "$API_SANS_SOURCES/src/app.py"
verifier "GF-5 : API sous contrat SANS SOURCES.md → viole quand même (transparence due)" \
  1 "VIOLATION: .*aucun SOURCES.md" "$API_SANS_SOURCES"

# Contre-épreuve : sans le marqueur, le même appel Stripe reste un scraping
# ordinaire aux yeux du garde — robots.txt et limite de débit restent exigés.
API_SANS_MARQUEUR="$(arbre api_sans_marqueur)"
printf 'r = requests.post("https://api.stripe.com/v1/charges")\n' \
  >> "$API_SANS_MARQUEUR/src/app.py"
verifier "GF-5 : appel Stripe SANS le marqueur → robots.txt toujours exigé" \
  1 "VIOLATION: .*sans mention de robots" "$API_SANS_MARQUEUR"

# --- verdict -----------------------------------------------------------------
echo
if [ "$ECHECS" -eq 0 ]; then
  echo "== $CAS cas, 0 échec — les garde-fous savent voir ce qu'ils prétendent voir =="
  exit 0
fi
echo "== $CAS cas, $ECHECS échec(s) — un garde-fou ne fait pas son travail =="
exit 1
