kayoslv@kayoslv:~$ wc -l -c ~/.local/bin/dino && nl -ba ~/.local/bin/dino
 272 9756 /home/kayoslv/.local/bin/dino
     1	#!/usr/bin/env bash
     2
     3	PROJECT_DIR="$(pwd)"
     4	TRANSPILE_DIR="$PROJECT_DIR/build/.transpiled"
     5
     6	resolve_target_file() {
     7	    local explicit_arg="$1"
     8	    [ -n "$explicit_arg" ] && echo "$explicit_arg" && return 0
     9	    [ -f "$PROJECT_DIR/main.cbl" ] && echo "$PROJECT_DIR/main.cbl" && return 0
    10
    11	    shopt -s nullglob
    12	    local root_cbls=("$PROJECT_DIR"/*.cbl)
    13	    shopt -u nullglob
    14
    15	    if [ ${#root_cbls[@]} -eq 1 ]; then
    16	        echo "${root_cbls}"
    17	        return 0
    18	    elif [ ${#root_cbls[@]} -gt 1 ]; then
    19	        echo "❌ Erro: Mais de um .cbl na raiz. Especifique: dino <comando> <arquivo.cbl>" >&2
    20	        return 1
    21	    else
    22	        echo "❌ Erro: Nenhum arquivo .cbl encontrado na raiz." >&2
    23	        return 1
    24	    fi
    25	}
    26
    27	cmd_init() {
    28	    echo "🦖 Inicializando projeto Dino COBOL em: $PROJECT_DIR"
    29	    mkdir -p "$PROJECT_DIR/src" "$PROJECT_DIR/build"
    30	    if [ -f "$PROJECT_DIR/main.cbl" ]; then
    31	        echo "⚠️  O arquivo main.cbl já existe."
    32	    else
    33	        cat << 'EOC' > "$PROJECT_DIR/main.cbl"
    34	msg varchar(60) = "Dino COBOL com Auto-TRIM!"
    35	idade number(3) = 25
    36
    37	DISPLAY "${msg} | Idade: ${idade}"
    38	STOP RUN.
    39	EOC
    40	        echo "✅ Criado: main.cbl"
    41	    fi
    42	    echo "✅ Criado: src/ e build/"
    43	}
    44
    45	transpile_file() {
    46	    python3 - "$1" "$2" "$3" << 'PYEOF'
    47	import sys, re
    48
    49	sys.argv.pop(0)
    50	in_path, out_path, prog_id = sys.argv.pop(0), sys.argv.pop(0), sys.argv.pop(0)
    51
    52	AREA_A = (
    53	    "IDENTIFICATION DIVISION", "ENVIRONMENT DIVISION", "DATA DIVISION", "PROCEDURE DIVISION",
    54	    "CONFIGURATION SECTION", "INPUT-OUTPUT SECTION", "FILE SECTION",
    55	    "WORKING-STORAGE SECTION", "LOCAL-STORAGE SECTION", "LINKAGE SECTION", "FD ", "SD "
    56	)
    57
    58	VAR_RE = re.compile(
    59	    r"^(?:(?P<scope>local|link)\s+)?(?:(?P<level>\d{2})\s+)?"
    60	    r"(?P<name>[A-Za-z][A-Za-z0-9_-]*)\s+"
    61	    r"(?P<dtype>string|str|varchar|char|number|num|int|decimal|snumber|snum)\s*"
    62	    r"\(\s*(?P<size>\d+)\s*(?:,\s*(?P<dec>\d+)\s*)?\)"
    63	    r"(?:\s*=\s*(?P<val>.+?))?\.?\s*$",
    64	    re.IGNORECASE
    65	)
    66
    67	STRING_VARS = set()
    68
    69	def parse_var(m):
    70	    scope = (m.group("scope") or "working").lower()
    71	    level = m.group("level") or "01"
    72	    name = m.group("name").upper()
    73	    dtype = m.group("dtype").lower()
    74	    size, dec, val = m.group("size"), m.group("dec"), m.group("val")
    75
    76	    if dtype in ("string", "str", "varchar", "char"):
    77	        STRING_VARS.add(name)
    78	        pic = f"PIC X({size})"
    79	    elif dtype in ("number", "num", "int", "decimal"):
    80	        pic = f"PIC 9({size})V9({dec})" if dec else f"PIC 9({size})"
    81	    else:
    82	        pic = f"PIC S9({size})V9({dec})" if dec else f"PIC S9({size})"
    83
    84	    if val is not None and scope != "link":
    85	        return scope, f"{level} {name} {pic} VALUE {val.strip()}."
    86	    return scope, f"{level} {name} {pic}."
    87
    88	def expand_template_strings(s):
    89	    if not s.upper().startswith("DISPLAY "):
    90	        return s
    91	    def repl_str(m):
    92	        q = '"' if m.group(1) == '`' else m.group(1)
    93	        content = m.group(2)
    94	        if "${" not in content:
    95	            return f"{q}{content}{q}"
    96	        tokens = re.split(r"\$\{\s*([A-Za-z0-9_-]+)\s*\}", content)
    97	        out = []
    98	        for idx, tok in enumerate(tokens):
    99	            if idx % 2 == 0:
   100	                if tok: out.append(f"{q}{tok}{q}")
   101	            else:
   102	                var_up = tok.upper()
   103	                if var_up in STRING_VARS:
   104	                    out.append(f"FUNCTION TRIM({var_up} TRAILING)")
   105	                else:
   106	                    out.append(tok)
   107	        return " ".join(out)
   108	    return re.sub(r"([\"'`])(.*?)\1", repl_str, s)
   109
   110	def format_line(text):
   111	    s = expand_template_strings(text.replace("\t", "    ").strip())
   112	    if not s: return []
   113	    if s.startswith("*>") or s.startswith("*"):
   114	        body = s.lstrip("*>").strip()
   115	        out = []
   116	        while len(body) > 64:
   117	            out.append("      * " + body[:64])
   118	            body = body[64:]
   119	        out.append("      * " + body)
   120	        return out
   121
   122	    u = s.upper()
   123	    is_a = any(u.startswith(k) for k in AREA_A) or (
   124	        re.match(r"^[A-Z0-9_-]+\.$", u) and not u.startswith(("END-", "EXIT", "STOP", "GOBACK", "CONTINUE"))
   125	    )
   126	    indent = "       " if is_a else "           "
   127	    if len(s) <= 72 - len(indent): return [indent + s]
   128
   129	    out, rem, first, in_str = [], s, True, False
   130	    while rem:
   131	        pref = "      -    " if (not first and in_str) else indent
   132	        lim = 72 - len(pref)
   133	        if len(rem) <= lim:
   134	            out.append(pref + rem)
   135	            break
   136	        chunk = rem[:lim]
   137	        if chunk.count('"') % 2 == 1 or chunk.count("'") % 2 == 1:
   138	            q = '"' if chunk.count('"') % 2 == 1 else "'"
   139	            out.append(pref + chunk)
   140	            rem = q + rem[lim:]
   141	            in_str = True
   142	        else:
   143	            idx = chunk.rfind(" ")
   144	            idx = lim if idx <= 0 else idx
   145	            out.append(pref + rem[:idx].rstrip())
   146	            rem = rem[idx:].lstrip()
   147	            in_str = False
   148	        first = False
   149	    return out
   150
   151	with open(in_path, "r", encoding="utf-8") as f:
   152	    raw = f.readlines()
   153
   154	hoisted = {"working": [], "local": [], "link": []}
   155	body, div = [], None
   156
   157	for line in raw:
   158	    s = line.strip()
   159	    s = re.sub(r"\bCALL\s+([\"'])([A-Za-z0-9_-]+)\1", lambda m: f"CALL {m.group(1)}{m.group(2).upper()}{m.group(1)}", s, flags=re.IGNORECASE)
   160	    u = s.upper()
   161
   162	    if not s.startswith("*"):
   163	        if u.startswith("IDENTIFICATION DIVISION"): div = "ID"
   164	        elif u.startswith("ENVIRONMENT DIVISION"): div = "ENV"
   165	        elif u.startswith("DATA DIVISION"): div = "DATA"
   166	        elif u.startswith("PROCEDURE DIVISION"): div = "PROC"
   167
   168	    m = VAR_RE.match(s)
   169	    if m:
   170	        scope, decl = parse_var(m)
   171	        if div == "DATA" and m.group("scope") is None:
   172	            body.append(decl + "\n")
   173	        else:
   174	            hoisted[scope].append(decl + "\n")
   175	    else:
   176	        body.append(s + "\n" if line.strip() else line)
   177
   178	if not any(not l.strip().startswith("*") and "PROCEDURE DIVISION" in l.upper() for l in body):
   179	    new_body, proc_injected = [], False
   180	    for l in body:
   181	        st, up = l.strip(), l.strip().upper()
   182	        if not proc_injected and st and not st.startswith("*") and not any(up.startswith(k) for k in AREA_A):
   183	            if up.startswith("USING "):
   184	                new_body.append(f"PROCEDURE DIVISION USING {st[6:].rstrip('.')}.\n")
   185	                proc_injected = True
   186	                continue
   187	            new_body.append("PROCEDURE DIVISION.\n")
   188	            proc_injected = True
   189	        new_body.append(l)
   190	    if not proc_injected: new_body.append("PROCEDURE DIVISION.\n")
   191	    body = new_body
   192
   193	if any(hoisted.values()):
   194	    if not any(not l.strip().startswith("*") and l.strip().upper().startswith("DATA DIVISION") for l in body):
   195	        p_idx = next((i for i, l in enumerate(body) if not l.strip().startswith("*") and l.strip().upper().startswith("PROCEDURE DIVISION")), len(body))
   196	        body = body[:p_idx] + ["DATA DIVISION.\n"] + body[p_idx:]
   197
   198	    for key, sec in [("working", "WORKING-STORAGE SECTION."), ("local", "LOCAL-STORAGE SECTION."), ("link", "LINKAGE SECTION.")]:
   199	        if not hoisted[key]: continue
   200	        s_idx = next((i for i, l in enumerate(body) if not l.strip().startswith("*") and l.strip().upper().startswith(sec)), None)
   201	        if s_idx is not None:
   202	            body = body[:s_idx + 1] + hoisted[key] + body[s_idx + 1:]
   203	        else:
   204	            p_idx = next((i for i, l in enumerate(body) if not l.strip().startswith("*") and l.strip().upper().startswith("PROCEDURE DIVISION")), len(body))
   205	            body = body[:p_idx] + [sec + "\n"] + hoisted[key] + body[p_idx:]
   206
   207	if not any(not l.strip().startswith("*") and "IDENTIFICATION DIVISION" in l.upper() for l in body):
   208	    body = ["IDENTIFICATION DIVISION.\n", f"PROGRAM-ID. {prog_id.upper()}.\n"] + body
   209
   210	final_lines = []
   211	for line in body:
   212	    final_lines.extend(format_line(line))
   213
   214	with open(out_path, "w", encoding="utf-8") as f:
   215	    f.write("\n".join(final_lines) + "\n")
   216	PYEOF
   217	}
   218
   219	cmd_build() {
   220	    local target_file
   221	    target_file="$(resolve_target_file "$1")" || exit 1
   222	    [ ! -f "$target_file" ] && echo "❌ Erro: Arquivo '$target_file' não encontrado." && exit 1
   223
   224	    local main_base="$(basename "$target_file")"
   225	    local bin_name="${main_base%.cbl}"
   226	    local output_bin="$PROJECT_DIR/build/$bin_name"
   227
   228	    echo "🦖 Transpilando '$main_base' -> build/$bin_name"
   229	    mkdir -p "$TRANSPILE_DIR/src"
   230	    transpile_file "$target_file" "$TRANSPILE_DIR/$main_base" "$bin_name"
   231
   232	    SRC_FILES=()
   233	    shopt -s nullglob
   234	    for f in "$PROJECT_DIR"/src/*.cbl; do
   235	        if [ ! -s "$f" ] || ! grep -q "[^[:space:]]" "$f"; then
   236	            echo "⚠️  Ignorando arquivo vazio: $(basename "$f")"
   237	            continue
   238	        fi
   239	        base=$(basename "$f")
   240	        transpile_file "$f" "$TRANSPILE_DIR/src/$base" "${base%.cbl}"
   241	        SRC_FILES+=("$TRANSPILE_DIR/src/$base")
   242	    done
   243	    shopt -u nullglob
   244
   245	    echo "⚙️  Compilando com GnuCOBOL (cobc)..."
   246	    if cobc -x -fstatic-call "$TRANSPILE_DIR/$main_base" "${SRC_FILES[@]}" -o "$output_bin"; then
   247	        echo "✅ Build concluído: build/$bin_name"
   248	    else
   249	        echo "❌ Falha na compilação do GnuCOBOL."
   250	        exit 1
   251	    fi
   252	}
   253
   254	cmd_run() {
   255	    local target_file
   256	    target_file="$(resolve_target_file "$1")" || exit 1
   257	    local main_base="$(basename "$target_file")"
   258	    local bin_name="${main_base%.cbl}"
   259	    local output_bin="$PROJECT_DIR/build/$bin_name"
   260
   261	    [ ! -x "$output_bin" ] && echo "❌ Erro: Binário 'build/$bin_name' não encontrado. Rode 'dino build' primeiro." && exit 1
   262	    echo "🚀 Executando $bin_name..."
   263	    echo "----------------------------------------"
   264	    "$output_bin"
   265	}
   266
   267	case "$1" in
   268	    init)  cmd_init ;;
   269	    build) cmd_build "$2" ;;
   270	    run)   cmd_run "$2" ;;
   271	    *)     echo "🦖 Dino COBOL CLI | Uso: dino <init|build|run> [arquivo.cbl]" && exit 1 ;;
   272	esac
