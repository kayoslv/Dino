#!/usr/bin/env bash

# ==============================================================================
# Configurações Globais
# ==============================================================================
PROJECT_DIR="$(pwd)"
TRANSPILE_DIR="$PROJECT_DIR/build/.transpiled"

# ==============================================================================
# Funções Auxiliares
# ==============================================================================
resolve_target_file() {
    if [ -f "$PROJECT_DIR/Main.cbl" ]; then
        echo "$PROJECT_DIR/Main.cbl"
        return 0
    else
        echo "❌ Erro: Arquivo obrigatório 'Main.cbl' (com M maiúsculo) não encontrado na raiz do projeto." >&2
        return 1
    fi
}


# ==============================================================================
# Motor de Transpilação (Dino COBOL -> GnuCOBOL)
# ==============================================================================
transpile_file() {
    python3 - "$1" "$2" "$3" << 'PYEOF'
import re
import sys

# --- Argumentos de Entrada ---
in_path, out_path, prog_id = sys.argv[1], sys.argv[2], sys.argv[3]

# --- Constantes e Expressões Regulares ---
AREA_A = (
    "IDENTIFICATION DIVISION",
    "ENVIRONMENT DIVISION",
    "DATA DIVISION",
    "PROCEDURE DIVISION",
    "CONFIGURATION SECTION",
    "INPUT-OUTPUT SECTION",
    "FILE SECTION",
    "WORKING-STORAGE SECTION",
    "LOCAL-STORAGE SECTION",
    "LINKAGE SECTION",
    "FD ",
    "SD ",
)

VAR_RE = re.compile(
    r"^(?:(?P<scope>local|link)\s+)?(?:(?P<level>\d{2})\s+)?"
    r"(?P<name>[A-Za-z][A-Za-z0-9_-]*)\s+"
    r"(?P<dtype>string|str|varchar|char|number|num|int|decimal|snumber|snum)\s*"
    r"\(\s*(?P<size>\d+)\s*(?:,\s*(?P<dec>\d+)\s*)?\)"
    r"(?:\s*=\s*(?P<val>.+?))?\.?\s*$",
    re.IGNORECASE,
)

STRING_VARS = set()


# --- Parsers e Transformações de Sintaxe ---
def parse_var(m):
    scope = (m.group("scope") or "working").lower()
    level = m.group("level") or "01"
    name = m.group("name").upper()
    dtype = m.group("dtype").lower()
    size = m.group("size")
    dec = m.group("dec")
    val = m.group("val")

    if dtype in ("string", "str", "varchar", "char"):
        STRING_VARS.add(name)
        pic = f"PIC X({size})"
    elif dtype in ("number", "num", "int", "decimal"):
        pic = f"PIC 9({size})V9({dec})" if dec else f"PIC 9({size})"
    else:
        pic = f"PIC S9({size})V9({dec})" if dec else f"PIC S9({size})"

    if val is not None and scope != "link":
        return scope, f"{level} {name} {pic} VALUE {val.strip()}."
    return scope, f"{level} {name} {pic}."


def normalize_condition(cond):
    parts = re.split(r"([\"'].*?[\"'])", cond.strip())
    for i in range(0, len(parts), 2):
        seg = parts[i]
        seg = seg.replace("==", "=")
        seg = seg.replace("!=", "<>")
        seg = seg.replace("&&", " AND ")
        seg = seg.replace("||", " OR ")
        seg = re.sub(r"\s+", " ", seg)
        parts[i] = seg
    return "".join(parts).strip()


def expand_sql_conditionals(lines):
    out = []
    block_stack = []  # Itens: ["IF", depth], ["CASE", 1] ou ["LOOP", 1]

    for raw_line in lines:
        s = raw_line.strip()
        if not s or s.startswith("*"):
            out.append(raw_line)
            continue

        # --- 1. IF <cond> THEN ---
        m_if = re.match(r"^if\s+(.+?)\s+then\.?$", s, re.IGNORECASE)
        if m_if:
            block_stack.append(["IF", 1])
            out.append(f"IF {normalize_condition(m_if.group(1))}\n")
            continue

        # --- 2. ELSE IF <cond> THEN ---
        m_elif = re.match(r"^(?:else\s+if|elsif)\s+(.+?)\s+then\.?$", s, re.IGNORECASE)
        if m_elif and block_stack and block_stack[-1][0] == "IF":
            block_stack[-1][1] += 1
            out.append("ELSE\n")
            out.append(f"IF {normalize_condition(m_elif.group(1))}\n")
            continue

        # --- 3. CASE ---
        if re.match(r"^case\.?$", s, re.IGNORECASE):
            block_stack.append(["CASE", 1])
            out.append("EVALUATE TRUE\n")
            continue

        # --- 4. WHEN <cond> THEN ---
        m_when = re.match(r"^when\s+(.+?)\s+then\.?$", s, re.IGNORECASE)
        if m_when:
            out.append(f"WHEN {normalize_condition(m_when.group(1))}\n")
            continue

        # --- 5. ELSE ---
        if re.match(r"^else\.?$", s, re.IGNORECASE):
            if block_stack and block_stack[-1][0] == "CASE":
                out.append("WHEN OTHER\n")
            else:
                out.append("ELSE\n")
            continue

        # --- 6. FOR (i = 1; i <= 10; i++) ---
        m_for = re.match(
            r"^for\s*\(?\s*([A-Za-z0-9_-]+)\s*=\s*([^\s;]+)\s*;\s*(.+?)\s*;\s*"
            r"([A-Za-z0-9_-]+)\s*(\+\+|--|\+=\s*[^\s\)]+|-=\s*[^\s\)]+)\s*\)?\.?$",
            s,
            re.IGNORECASE,
        )
        if m_for:
            var_name = m_for.group(1).upper()
            start_val = m_for.group(2)
            cond = normalize_condition(m_for.group(3))
            step_op = m_for.group(5).replace(" ", "")
            if step_op == "++":
                by_val = "1"
            elif step_op == "--":
                by_val = "-1"
            elif step_op.startswith("+="):
                by_val = step_op[2:]
            else:
                by_val = "-" + step_op[2:]

            block_stack.append(["LOOP", 1])
            out.append(
                f"PERFORM VARYING {var_name} FROM {start_val} BY {by_val} UNTIL NOT ({cond})\n"
            )
            continue

        # --- 7. WHILE <cond> DO ---
        m_while = re.match(r"^while\s+(.+?)\s+do\.?$", s, re.IGNORECASE)
        if m_while:
            block_stack.append(["LOOP", 1])
            out.append(f"PERFORM UNTIL NOT ({normalize_condition(m_while.group(1))})\n")
            continue

        # --- 8. REPEAT <N> TIMES ---
        m_rep = re.match(r"^repeat\s+([A-Za-z0-9_-]+)\s+times\.?$", s, re.IGNORECASE)
        if m_rep:
            block_stack.append(["LOOP", 1])
            out.append(f"PERFORM {m_rep.group(1)} TIMES\n")
            continue

        # --- 9. BREAK e CONTINUE ---
        if re.match(r"^break\.?$", s, re.IGNORECASE):
            out.append("EXIT PERFORM\n")
            continue
        if re.match(r"^continue\.?$", s, re.IGNORECASE):
            out.append("EXIT PERFORM CYCLE\n")
            continue

        # --- 10. END (fecha IF, CASE ou LOOP na ordem exata da pilha!) ---
        if re.match(r"^end(?:\s+if|\s+case|\s+for|\s+while|\s+loop)?\.?$", s, re.IGNORECASE) and block_stack:
            b_type, depth = block_stack.pop()
            if b_type == "IF":
                for _ in range(depth):
                    out.append("END-IF\n")
            elif b_type == "CASE":
                out.append("END-EVALUATE\n")
            elif b_type == "LOOP":
                out.append("END-PERFORM\n")
            continue

        # --- 11. Operadores rápidos (x++, x--, x += val, x -= val) ---
        m_inc = re.match(r"^([A-Za-z0-9_-]+)\s*(\+\+|--)\.?\s*$", s)
        if m_inc:
            var_u = m_inc.group(1).upper()
            stmt = f"ADD 1 TO {var_u}" if m_inc.group(2) == "++" else f"SUBTRACT 1 FROM {var_u}"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        m_aug = re.match(r"^([A-Za-z0-9_-]+)\s*(\+=|-=)\s*(.+?)\.?\s*$", s)
        if m_aug:
            var_u = m_aug.group(1).upper()
            val = m_aug.group(3).strip()
            stmt = f"ADD {val} TO {var_u}" if m_aug.group(2) == "+=" else f"SUBTRACT {val} FROM {var_u}"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        # --- 11.5 Atalho RUN <paragrafo> -> PERFORM <PARAGRAFO> ---
        m_run = re.match(r"^run\s+([A-Za-z][A-Za-z0-9_-]*)\.?$", s, re.IGNORECASE)
        if m_run:
            stmt = f"PERFORM {m_run.group(1).upper()}"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        # --- 11.6 Entrada de dados moderna: input var | input "prompt" var | var = input("prompt") ---
        m_in_py = re.match(
            r'^([A-Za-z][A-Za-z0-9_-]*)\s*=\s*input\(\s*([\"\'].*?[\"\'])\s*\)\.?$',
            s,
            re.IGNORECASE,
        )
        if m_in_py:
            var_u = m_in_py.group(1).upper()
            prompt = m_in_py.group(2)
            out.append(f"DISPLAY {prompt} WITH NO ADVANCING\n")
            out.append(f"ACCEPT {var_u}\n")
            continue

        m_in_prompt = re.match(
            r'^input\s+([\"\'].*?[\"\'])\s+([A-Za-z][A-Za-z0-9_-]*)\.?$',
            s,
            re.IGNORECASE,
        )
        if m_in_prompt:
            prompt = m_in_prompt.group(1)
            var_u = m_in_prompt.group(2).upper()
            out.append(f"DISPLAY {prompt} WITH NO ADVANCING\n")
            out.append(f"ACCEPT {var_u}\n")
            continue

        m_in_simple = re.match(
            r'^input\s+([A-Za-z][A-Za-z0-9_-]*)\.?$',
            s,
            re.IGNORECASE,
        )
        if m_in_simple:
            var_u = m_in_simple.group(1).upper()
            out.append(f"ACCEPT {var_u}\n")
            continue



        # --- 12. Atribuição direta (x = "valor" -> MOVE | x = a + b -> COMPUTE) ---
        m_assign = re.match(
            r"^(?!if\b|else\b|when\b|while\b|for\b)([A-Za-z][A-Za-z0-9_-]*)\s*=\s*(.+?)\.?\s*$",
            s,
            re.IGNORECASE,
        )
        if m_assign:
            target = m_assign.group(1).upper()
            expr = m_assign.group(2).strip()
            # Tira strings e ignora hífens dentro de identificadores COBOL (ex: taxa-juros)
            no_str = re.sub(r"([\"']).*?\1", "", expr)
            if re.search(r"[\+\*/]|(?<![A-Za-z0-9_])-(?![A-Za-z0-9_])", no_str):
                stmt = f"COMPUTE {target} = {expr}"
            else:
                stmt = f"MOVE {expr} TO {target}"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        # Protege blocos abertos contra ponto final acidental
        if block_stack and s.endswith(".") and not re.match(r"^[A-Za-z0-9_-]+\.$", s):
            s = s[:-1].rstrip()

        out.append(s + "\n")

    return out


def expand_template_strings(s):
    if not s.upper().startswith("DISPLAY "):
        return s

    def repl_str(m):
        q = '"' if m.group(1) == "`" else m.group(1)
        content = m.group(2)

        if "${" not in content:
            return f"{q}{content}{q}"

        tokens = re.split(r"\$\{\s*([A-Za-z0-9_-]+)\s*\}", content)
        out = []

        for idx, tok in enumerate(tokens):
            if idx % 2 == 0:
                if tok:
                    out.append(f"{q}{tok}{q}")
            else:
                var_up = tok.upper()
                if var_up in STRING_VARS:
                    out.append(f"FUNCTION TRIM({var_up} TRAILING)")
                else:
                    out.append(tok)

        return " ".join(out)

    return re.sub(r"([\"'`])(.*?)\1", repl_str, s)


# --- Formatador de Formato Fixo COBOL (Colunas 7-72) ---
def format_line(text):
    s = expand_template_strings(text.replace("\t", "    ").strip())
    if not s:
        return []

    if s.startswith("*>") or s.startswith("*"):
        body = s.lstrip("*>").strip()
        out = []
        while len(body) > 64:
            out.append("      * " + body[:64])
            body = body[64:]
        out.append("      * " + body)
        return out

    u = s.upper()
    is_a = any(u.startswith(k) for k in AREA_A) or (
        re.match(r"^[A-Z0-9_-]+\.$", u)
        and not u.startswith(("END-", "EXIT", "STOP", "GOBACK", "CONTINUE"))
    )
    indent = "       " if is_a else "           "

    if len(s) <= 72 - len(indent):
        return [indent + s]

    out = []
    rem = s
    first = True
    in_str = False

    while rem:
        pref = "      -    " if (not first and in_str) else indent
        lim = 72 - len(pref)

        if len(rem) <= lim:
            out.append(pref + rem)
            break

        chunk = rem[:lim]
        if chunk.count('"') % 2 == 1 or chunk.count("'") % 2 == 1:
            q = '"' if chunk.count('"') % 2 == 1 else "'"
            out.append(pref + chunk)
            rem = q + rem[lim:]
            in_str = True
        else:
            idx = chunk.rfind(" ")
            idx = lim if idx <= 0 else idx
            out.append(pref + rem[:idx].rstrip())
            rem = rem[idx:].lstrip()
            in_str = False

        first = False

    return out


# --- Pipeline Principal de Transpilação ---
def main():
    with open(in_path, "r", encoding="utf-8") as f:
        raw = f.readlines()

        if prog_id == "Main":
            code_only = [
                l.strip() for l in raw
                if l.strip() and not l.strip().startswith("*")
            ]
            has_main_para = any(l == "Main." for l in code_only)
            has_stop_run = any(re.match(r"^stop\s+run\.?$", l, re.IGNORECASE) for l in code_only)

            if not has_main_para:
                print("❌ Erro em Main.cbl: O parágrafo obrigatório 'Main.' (com M maiúsculo) não foi encontrado.", file=sys.stderr)
                sys.exit(1)
            if not has_stop_run:
                print("❌ Erro em Main.cbl: O encerramento obrigatório 'stop run.' não foi encontrado.", file=sys.stderr)
                sys.exit(1)


    hoisted = {"working": [], "local": [], "link": []}
    body = []
    div = None

    # 1. Leitura, normalização de CALL e hoisting de variáveis
    for line in raw:
        s = line.strip()
        s = re.sub(
            r"\bCALL\s+([\"'])([A-Za-z0-9_-]+)\1",
            lambda m: f"CALL {m.group(1)}{m.group(2).upper()}{m.group(1)}",
            s,
            flags=re.IGNORECASE,
        )
        u = s.upper()

        if not s.startswith("*"):
            if u.startswith("IDENTIFICATION DIVISION"):
                div = "ID"
            elif u.startswith("ENVIRONMENT DIVISION"):
                div = "ENV"
            elif u.startswith("DATA DIVISION"):
                div = "DATA"
            elif u.startswith("PROCEDURE DIVISION"):
                div = "PROC"

        m = VAR_RE.match(s)
        if m:
            scope, decl = parse_var(m)
            if div == "DATA" and m.group("scope") is None:
                body.append(decl + "\n")
            else:
                hoisted[scope].append(decl + "\n")
        else:
            body.append(s + "\n" if line.strip() else line)

    body = expand_sql_conditionals(body)

    # 2. Injeção automática da PROCEDURE DIVISION
    has_proc = any(
        not l.strip().startswith("*") and "PROCEDURE DIVISION" in l.upper()
        for l in body
    )
    if not has_proc:
        new_body = []
        proc_injected = False

        for l in body:
            st = l.strip()
            up = st.upper()

            if (
                not proc_injected
                and st
                and not st.startswith("*")
                and not any(up.startswith(k) for k in AREA_A)
            ):
                if up.startswith("USING "):
                    new_body.append(f"PROCEDURE DIVISION USING {st[6:].rstrip('.')}.\n")
                    proc_injected = True
                    continue
                new_body.append("PROCEDURE DIVISION.\n")
                proc_injected = True

            new_body.append(l)

        if not proc_injected:
            new_body.append("PROCEDURE DIVISION.\n")
        body = new_body

    # 3. Injeção automática da DATA DIVISION e suas seções
    if any(hoisted.values()):
        has_data = any(
            not l.strip().startswith("*") and l.strip().upper().startswith("DATA DIVISION")
            for l in body
        )
        if not has_data:
            p_idx = next(
                (
                    i
                    for i, l in enumerate(body)
                    if not l.strip().startswith("*")
                    and l.strip().upper().startswith("PROCEDURE DIVISION")
                ),
                len(body),
            )
            body = body[:p_idx] + ["DATA DIVISION.\n"] + body[p_idx:]

        sections = [
            ("working", "WORKING-STORAGE SECTION."),
            ("local", "LOCAL-STORAGE SECTION."),
            ("link", "LINKAGE SECTION."),
        ]
        for key, sec in sections:
            if not hoisted[key]:
                continue

            s_idx = next(
                (
                    i
                    for i, l in enumerate(body)
                    if not l.strip().startswith("*") and l.strip().upper().startswith(sec)
                ),
                None,
            )
            if s_idx is not None:
                body = body[: s_idx + 1] + hoisted[key] + body[s_idx + 1 :]
            else:
                p_idx = next(
                    (
                        i
                        for i, l in enumerate(body)
                        if not l.strip().startswith("*")
                        and l.strip().upper().startswith("PROCEDURE DIVISION")
                    ),
                    len(body),
                )
                body = body[:p_idx] + [sec + "\n"] + hoisted[key] + body[p_idx:]

    # 4. Injeção automática da IDENTIFICATION DIVISION
    has_id = any(
        not l.strip().startswith("*") and "IDENTIFICATION DIVISION" in l.upper()
        for l in body
    )
    if not has_id:
        body = [
            "IDENTIFICATION DIVISION.\n",
            f"PROGRAM-ID. {prog_id.upper()}.\n",
        ] + body

    # 5. Formatação final e gravação do arquivo transpilado
    final_lines = []
    for line in body:
        final_lines.extend(format_line(line))

    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(final_lines) + "\n")


if __name__ == "__main__":
    main()
PYEOF
}

# ==============================================================================
# Comandos da CLI
# ==============================================================================
cmd_init() {
    echo "🦖 Inicializando projeto Dino COBOL em: $PROJECT_DIR"
    mkdir -p "$PROJECT_DIR/src" "$PROJECT_DIR/build"

    if [ -f "$PROJECT_DIR/Main.cbl" ] || [ -f "$PROJECT_DIR/main.cbl" ]; then
        echo "⚠️  O arquivo Main.cbl já existe."
    else
        cat << 'EOC' > "$PROJECT_DIR/Main.cbl"
msg varchar(60) = "Dino COBOL com Auto-TRIM!"
idade number(3) = 25

Main.
    DISPLAY "${msg} | Idade: ${idade}"
    STOP RUN.
EOC
        echo "✅ Criado: Main.cbl"
    fi

    echo "✅ Criado: src/ e build/"
}

cmd_build() {
    local target_file
    target_file="$(resolve_target_file "$1")" || exit 1

    if [ ! -f "$target_file" ]; then
        echo "❌ Erro: Arquivo '$target_file' não encontrado."
        exit 1
    fi

    local main_base
    local bin_name
    local output_bin
    main_base="$(basename "$target_file")"
    bin_name="${main_base%.cbl}"
    output_bin="$PROJECT_DIR/build/$bin_name"

    echo "🦖 Transpilando '$main_base' -> build/$bin_name"
    mkdir -p "$TRANSPILE_DIR/src"
    transpile_file "$target_file" "$TRANSPILE_DIR/$main_base" "$bin_name" || exit 1

    local SRC_FILES=()
    local base
    shopt -s nullglob
    for f in "$PROJECT_DIR"/src/*.cbl; do
        if [ ! -s "$f" ] || ! grep -q "[^[:space:]]" "$f"; then
            echo "⚠️  Ignorando arquivo vazio: $(basename "$f")"
            continue
        fi
        base="$(basename "$f")"
        transpile_file "$f" "$TRANSPILE_DIR/src/$base" "${base%.cbl}" || exit 1
        SRC_FILES+=("$TRANSPILE_DIR/src/$base")
    done
    shopt -u nullglob

    echo "⚙️  Compilando com GnuCOBOL (cobc)..."
    if cobc -x -fstatic-call "$TRANSPILE_DIR/$main_base" "${SRC_FILES[@]}" -o "$output_bin"; then
        echo "✅ Build concluído: build/$bin_name"
    else
        echo "❌ Falha na compilação do GnuCOBOL."
        exit 1
    fi
}


cmd_run() {
    local target_file
    target_file="$(resolve_target_file "$1")" || exit 1

    local main_base
    local bin_name
    local output_bin
    main_base="$(basename "$target_file")"
    bin_name="${main_base%.cbl}"
    output_bin="$PROJECT_DIR/build/$bin_name"

    if [ ! -x "$output_bin" ]; then
        echo "❌ Erro: Binário 'build/$bin_name' não encontrado. Rode 'dino build' primeiro."
        exit 1
    fi

    echo "🚀 Executando $bin_name..."
    echo "----------------------------------------"
    "$output_bin"
}

# ==============================================================================
# Ponto de Entrada (Router)
# ==============================================================================
case "$1" in
    init)  cmd_init ;;
    build) cmd_build "$2" ;;
    run)   cmd_run "$2" ;;
    *)     echo "🦖 Dino COBOL CLI | Uso: dino <init|build|run> [arquivo.cbl]" && exit 1 ;;
esac
