#!/usr/bin/env bash

# ==============================================================================
# Configurações Globais
# ==============================================================================
PROJECT_DIR="$(pwd)"
TRANSPILE_DIR=""
KEEP_TEMP=0

cleanup_transpile_dir() {
    if [ "$KEEP_TEMP" -eq 0 ] && [ -n "$TRANSPILE_DIR" ] && [ -d "$TRANSPILE_DIR" ]; then
        rm -rf "$TRANSPILE_DIR"
    fi
}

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
    python3 - "$1" "$2" "$3" "$4" << 'PYEOF'
import os
import re
import sys

# --- Argumentos de Entrada ---
in_path = sys.argv[1]
out_path = sys.argv[2]
prog_id = sys.argv[3]
project_dir = sys.argv[4] if len(sys.argv) > 4 else os.getcwd()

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

VAR_INPUT_RE = re.compile(
    r"^(?:(?P<scope>local|link)\s+)?(?:(?P<level>\d{2})\s+)?"
    r"(?P<name>[A-Za-z][A-Za-z0-9_-]*)\s+"
    r"(?P<dtype>string|str|varchar|char|number|num|int|decimal|snumber|snum)\s*"
    r"\(\s*(?P<size>\d+)\s*(?:,\s*(?P<dec>\d+)\s*)?\)\s*=\s*"
    r"input\(\s*(?P<prompt>[\"'].*?[\"'])?\s*\)\.?$",
    re.IGNORECASE,
)

PARAM_RE = re.compile(
    r"^(?:(?P<out>out)\s+)?(?P<name>[A-Za-z][A-Za-z0-9_-]*)\s+"
    r"(?P<dtype>string|str|varchar|char|number|num|int|decimal|snumber|snum)\s*"
    r"\(\s*(?P<size>\d+)\s*(?:,\s*(?P<dec>\d+)\s*)?\)$",
    re.IGNORECASE,
)

IMPORT_RE = re.compile(r'^import\s+"([^"]+)"\.?$', re.IGNORECASE)
# 1. Nas constantes lá em cima:
FUNC_SIG_RE = re.compile(r"^([A-Za-z][A-Za-z0-9_-]*)\s*\((.*)\)\.$")

STRING_VARS = set()
VAR_TYPES = {}

FILE_CONN_RE = re.compile(
    r"^(?P<name>[A-Za-z][A-Za-z0-9_-]*)\s+"
    r"(?P<dtype>string|str|varchar|char)\s*\(\s*(?P<size>\d+)\s*\)\s*=\s*"
    r"file\(\s*(?P<quote>[\"'])(?P<path>[^\"']+)(?P=quote)\s*\)\.?$",
    re.IGNORECASE,
)

FILE_FIELD_RE = re.compile(
    r"^(?:(?P<level>\d{2})\s+)?"
    r"(?P<name>[A-Za-z][A-Za-z0-9_-]*)\s+"
    r"(?P<dtype>string|str|varchar|char|number|num|int|decimal|snumber|snum)\s*"
    r"\(\s*(?P<size>\d+)\s*(?:,\s*(?P<dec>\d+)\s*)?\)\.?$",
    re.IGNORECASE,
)


# --- Parsers e Transformações de Sintaxe ---
def normalize_dtype(dtype):
    d = dtype.lower()
    if d in ("string", "str", "varchar", "char"):
        return "string"
    if d in ("number", "num", "int", "decimal"):
        return "number"
    return "snumber"


def build_pic(dtype, size, dec):
    if dtype == "string":
        return f"PIC X({size})"
    if dtype == "number":
        return f"PIC 9({size})V9({dec})" if dec else f"PIC 9({size})"
    return f"PIC S9({size})V9({dec})" if dec else f"PIC S9({size})"


def register_and_format_var(scope, level, name, dtype, size, dec, val=None):
    norm_type = normalize_dtype(dtype)
    VAR_TYPES[name] = {
        "dtype": norm_type,
        "size": size,
        "dec": dec,
        "raw_type": f"{dtype}({size}{f', {dec}' if dec else ''})",
    }

    if norm_type == "string":
        STRING_VARS.add(name)

    pic = build_pic(norm_type, size, dec)

    if val is not None and scope != "link":
        return scope, f"{level} {name} {pic} VALUE {val.strip()}."
    return scope, f"{level} {name} {pic}."


def parse_var(m):
    scope = (m.group("scope") or "working").lower()
    level = m.group("level") or "01"
    name = m.group("name").upper()
    dtype = m.group("dtype").lower()
    size = int(m.group("size"))
    dec = int(m.group("dec")) if m.group("dec") else 0
    val = m.group("val")
    return register_and_format_var(scope, level, name, dtype, size, dec, val)


def parse_signature_line(line_str, expected_name):
    m = FUNC_SIG_RE.match(line_str.strip())
    if not m:
        return None
    fn_name = m.group(1)
    if not fn_name[0].isupper():
        print(
            f"❌ Erro em {expected_name}.cbl: A função '{fn_name}' deve iniciar com letra maiúscula.",
            file=sys.stderr,
        )
        sys.exit(1)
    if fn_name != expected_name:
        print(
            f"❌ Erro em {expected_name}.cbl: A função '{fn_name}' deve ter o mesmo nome case-sensitive do arquivo '{expected_name}'.",
            file=sys.stderr,
        )
        sys.exit(1)

    raw_params = m.group(2).strip()
    if not raw_params:
        return []

    params = []
    for p in re.split(r",\s*(?![^()]*\))", raw_params):
        pm = PARAM_RE.match(p.strip())
        if not pm:
            print(
                f"❌ Erro de sintaxe no parâmetro '{p.strip()}' de {expected_name}.cbl.",
                file=sys.stderr,
            )
            sys.exit(1)
        is_out = bool(pm.group("out"))
        p_name = pm.group("name").upper()
        dtype = normalize_dtype(pm.group("dtype"))
        size = int(pm.group("size"))
        dec = int(pm.group("dec")) if pm.group("dec") else 0
        params.append(
            {
                "name": p_name,
                "out": is_out,
                "dtype": dtype,
                "size": size,
                "dec": dec,
                "raw_type": f"{pm.group('dtype').lower()}({size}{f', {dec}' if dec else ''})",
            }
        )
    return params


def resolve_import_path(imp_path):
    real_root = os.path.realpath(project_dir)
    candidates = [
        imp_path,
        os.path.join(project_dir, imp_path),
        os.path.join(os.path.dirname(os.path.abspath(in_path)), imp_path),
    ]
    for cand in candidates:
        real_cand = os.path.realpath(cand)
        if os.path.commonpath([real_root, real_cand]) != real_root:
            continue
        if os.path.isfile(real_cand):
            return real_cand
    return None


def inspect_module_contract(imp_path):
    resolved_path = resolve_import_path(imp_path)
    if not resolved_path:
        print(
            f"❌ Erro: Módulo importado '{imp_path}' não encontrado dentro do projeto.",
            file=sys.stderr,
        )
        sys.exit(1)

    mod_name = os.path.splitext(os.path.basename(resolved_path))[0]
    if not mod_name[0].isupper():
        print(
            f"❌ Erro: O módulo '{imp_path}' deve iniciar com letra maiúscula (ex: {mod_name[0].upper() + mod_name[1:]}.cbl).",
            file=sys.stderr,
        )
        sys.exit(1)

    with open(resolved_path, "r", encoding="utf-8") as f:
        lines = strip_block_comments(f.readlines())

    first_sig_line = next(
        (
            l.strip()
            for l in lines
            if l.strip()
            and not l.strip().startswith("*")
            and not IMPORT_RE.match(l.strip())
        ),
        "",
    )
    params = parse_signature_line(first_sig_line, mod_name)
    if params is None:
        print(
            f"❌ Erro em {imp_path}: Assinatura obrigatória '{mod_name}(...).' não encontrada.",
            file=sys.stderr,
        )
        sys.exit(1)
    return mod_name, params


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


def expand_sql_conditionals(lines, prog_name, declared_paragraphs, declared_files):
    out = []
    block_stack = []  # Itens: ["IF", depth], ["CASE", 1], ["LOOP", 1] ou ["READ_LOOP", 1]
    opened_files = []
    closed_files = set()

    for raw_line in lines:
        s = raw_line.strip()
        if not s or s.startswith("*"):
            out.append(raw_line)
            continue

        # --- Fechamento automático dos arquivos abertos antes de STOP RUN / GOBACK ---
        if re.match(r"^(?:STOP\s+RUN|GOBACK)\.?$", s, re.IGNORECASE):
            for f_u in opened_files:
                if f_u not in closed_files:
                    out.append(f"CLOSE {f_u}.\n")
                    closed_files.add(f_u)
            out.append(s + ("\n" if s.endswith(".") else ".\n"))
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

        # --- 7. WHILE READ <arquivo> DO e WHILE <cond> DO ---
        m_while_read = re.match(
            r"^while\s+read\s+([A-Za-z][A-Za-z0-9_-]*)\s+do\.?$", s, re.IGNORECASE
        )
        if m_while_read:
            raw_file = m_while_read.group(1)
            file_u = raw_file.upper()
            if file_u not in declared_files:
                print(
                    f"❌ Erro em {prog_name}.cbl: Arquivo '{raw_file}' não foi declarado.",
                    file=sys.stderr,
                )
                sys.exit(1)
            block_stack.append(["READ_LOOP", 1])
            out.append(f"MOVE 0 TO DINO_EOF_{file_u}\n")
            out.append(f"PERFORM UNTIL DINO_EOF_{file_u} = 1\n")
            out.append(f"READ {file_u}\n")
            out.append("AT END\n")
            out.append(f"MOVE 1 TO DINO_EOF_{file_u}\n")
            out.append("NOT AT END\n")
            continue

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

        # --- 10. END (fecha IF, CASE, LOOP ou READ_LOOP na ordem exata da pilha!) ---
        if re.match(r"^end(?:\s+if|\s+case|\s+for|\s+while|\s+loop)?\.?$", s, re.IGNORECASE) and block_stack:
            b_type, depth = block_stack.pop()
            if b_type == "IF":
                for _ in range(depth):
                    out.append("END-IF\n")
            elif b_type == "CASE":
                out.append("END-EVALUATE\n")
            elif b_type == "LOOP":
                out.append("END-PERFORM\n")
            elif b_type == "READ_LOOP":
                out.append("END-READ\n")
                out.append("END-PERFORM" + ("\n" if block_stack else ".\n"))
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

        # --- 11.5 Atalho RUN <paragrafo | arquivo> ---
        m_run = re.match(r"^run\s+([A-Za-z][A-Za-z0-9_-]*)\.?$", s, re.IGNORECASE)
        if m_run:
            raw_para = m_run.group(1)
            para_u = raw_para.upper()
            if para_u in declared_files:
                continue
            if para_u not in declared_paragraphs:
                print(
                    f"❌ Erro em {prog_name}.cbl: Parágrafo interno '{raw_para}' chamado com 'run', mas não foi declarado no arquivo.",
                    file=sys.stderr,
                )
                sys.exit(1)
            stmt = f"PERFORM {para_u}"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        # --- 11.6 Ciclo de vida de arquivos: open, write, rewrite, close ---
        m_open = re.match(
            r"^open\s+(input|output|extend|io|i-o)\s+([A-Za-z][A-Za-z0-9_-]*)\.?$",
            s,
            re.IGNORECASE,
        )
        if m_open:
            raw_mode = m_open.group(1).lower()
            raw_file = m_open.group(2)
            file_u = raw_file.upper()
            if file_u not in declared_files:
                print(
                    f"❌ Erro em {prog_name}.cbl: Arquivo '{raw_file}' não foi declarado.",
                    file=sys.stderr,
                )
                sys.exit(1)
            cobol_mode = "I-O" if raw_mode in ("io", "i-o") else raw_mode.upper()
            if file_u not in opened_files:
                opened_files.append(file_u)
            closed_files.discard(file_u)
            stmt = f"OPEN {cobol_mode} {file_u}"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        m_write = re.match(
            r"^(write|rewrite)\s+([A-Za-z][A-Za-z0-9_-]*)\.?$",
            s,
            re.IGNORECASE,
        )
        if m_write:
            op_u = m_write.group(1).upper()
            raw_file = m_write.group(2)
            file_u = raw_file.upper()
            if file_u not in declared_files:
                print(
                    f"❌ Erro em {prog_name}.cbl: Arquivo '{raw_file}' não foi declarado.",
                    file=sys.stderr,
                )
                sys.exit(1)
            stmt = f"{op_u} {file_u}_REC"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        m_close = re.match(
            r"^close\s+([A-Za-z][A-Za-z0-9_-]*)\.?$",
            s,
            re.IGNORECASE,
        )
        if m_close:
            raw_file = m_close.group(1)
            file_u = raw_file.upper()
            if file_u not in declared_files:
                print(
                    f"❌ Erro em {prog_name}.cbl: Arquivo '{raw_file}' não foi declarado.",
                    file=sys.stderr,
                )
                sys.exit(1)
            closed_files.add(file_u)
            stmt = f"CLOSE {file_u}"
            out.append(stmt + ("\n" if block_stack else ".\n"))
            continue

        # --- 11.7 Entrada de dados moderna: input var | input "prompt" var | var = input("prompt") ---
        m_in_py = re.match(
            r'^([A-Za-z][A-Za-z0-9_-]*)\s*=\s*input\(\s*([\"\'].*?[\"\'])?\s*\)\.?$',
            s,
            re.IGNORECASE,
        )
        if m_in_py:
            var_u = m_in_py.group(1).upper()
            prompt = m_in_py.group(2)
            if prompt:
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

    for file_u, meta in declared_files.items():
        if file_u not in opened_files:
            print(
                f"❌ Erro em {prog_name}.cbl: O arquivo '{meta['raw_name']}' foi declarado, mas nunca foi aberto com 'open input/output/extend/io {meta['raw_name']}'.",
                file=sys.stderr,
            )
            sys.exit(1)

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


def strip_block_comments(lines):
    out = []
    depth = 0

    for raw_line in lines:
        line = raw_line.rstrip("\r\n")
        tokens = re.split(r'("[^"]*"|\'[^\']*\')', line)
        result_parts = []

        for idx, tok in enumerate(tokens):
            if idx % 2 == 1:
                if depth == 0:
                    result_parts.append(tok)
                continue

            pos = 0
            while pos < len(tok):
                next_open = tok.find("/*", pos)
                next_close = tok.find("*/", pos)

                if next_open == -1 and next_close == -1:
                    if depth == 0:
                        result_parts.append(tok[pos:])
                    break

                if next_open != -1 and (next_close == -1 or next_open < next_close):
                    if depth == 0 and pos < next_open:
                        result_parts.append(tok[pos:next_open])
                    depth += 1
                    pos = next_open + 2
                else:
                    if depth > 0:
                        depth -= 1
                    pos = next_close + 2

        rebuilt = "".join(result_parts).strip()
        out.append(rebuilt + "\n" if rebuilt else "\n")

    return out


def ensure_trailing_period(lines):
    for i in range(len(lines) - 1, -1, -1):
        st = lines[i].strip()
        if not st or st.startswith("*"):
            continue
        if not st.endswith("."):
            lines[i] = st + ".\n"
        break


def extract_file_blocks(raw_lines, prog_id, hoisted, file_controls):
    declared_files = {}
    cleaned_lines = []

    func_started = False
    func_closed = False
    in_other_para = False

    i = 0
    n = len(raw_lines)
    while i < n:
        s = raw_lines[i].strip()

        if FUNC_SIG_RE.match(s):
            func_started = True
            cleaned_lines.append(raw_lines[i])
            i += 1
            continue

        if s == ".":
            if func_started and not func_closed and not in_other_para:
                func_closed = True
            elif in_other_para:
                in_other_para = False
            cleaned_lines.append(raw_lines[i])
            i += 1
            continue

        u = s.upper()
        if (
            re.match(r"^[A-Za-z][A-Za-z0-9_-]*\.$", s)
            and not any(u.startswith(k) for k in AREA_A)
            and not u.startswith(("END-", "EXIT", "STOP", "GOBACK", "CONTINUE"))
            and not in_other_para
        ):
            block_name = s[:-1]
            j = i + 1
            block_body = []
            found_end = False

            while j < n:
                sj = raw_lines[j].strip()
                if sj == ".":
                    found_end = True
                    break
                block_body.append(sj)
                j += 1

            has_file_decl = any(
                re.search(r"=\s*file\s*\(", line_txt, re.IGNORECASE)
                for line_txt in block_body
                if line_txt and not line_txt.startswith("*")
            )

            if has_file_decl:
                if not found_end:
                    print(
                        f"❌ Erro em {prog_id}.cbl: Feche o bloco de arquivo '{block_name}.' com '.' isolado.",
                        file=sys.stderr,
                    )
                    sys.exit(1)
                if not block_name[0].islower():
                    print(
                        f"❌ Erro em {prog_id}.cbl: O bloco de arquivo '{block_name}.' deve iniciar com letra minúscula.",
                        file=sys.stderr,
                    )
                    sys.exit(1)
                if not func_closed:
                    print(
                        f"❌ Erro em {prog_id}.cbl: O bloco de arquivo '{block_name}.' deve ficar abaixo da função '{prog_id}()'.",
                        file=sys.stderr,
                    )
                    sys.exit(1)

                file_u = block_name.upper()
                if file_u in declared_files:
                    print(
                        f"❌ Erro em {prog_id}.cbl: Arquivo '{block_name}' declarado mais de uma vez.",
                        file=sys.stderr,
                    )
                    sys.exit(1)

                conn_info = None
                fields = []

                for line_txt in block_body:
                    if not line_txt or line_txt.startswith("*"):
                        continue

                    if re.search(r"=\s*file\s*\(", line_txt, re.IGNORECASE):
                        mc = FILE_CONN_RE.match(line_txt)
                        if not mc:
                            print(
                                f"❌ Erro em {prog_id}.cbl: Conexão inválida '{line_txt}'. Use: nome_conn varchar(50) = file(\"caminho/arquivo.dat\")",
                                file=sys.stderr,
                            )
                            sys.exit(1)
                        if conn_info is not None:
                            print(
                                f"❌ Erro em {prog_id}.cbl: O bloco '{block_name}' deve ter apenas uma conexão '= file(...)'.",
                                file=sys.stderr,
                            )
                            sys.exit(1)
                        conn_info = {
                            "name": mc.group("name").upper(),
                            "dtype": mc.group("dtype").lower(),
                            "size": int(mc.group("size")),
                            "path": mc.group("path"),
                        }
                        continue

                    mf = FILE_FIELD_RE.match(line_txt)
                    if not mf:
                        print(
                            f"❌ Erro em {prog_id}.cbl: Campo inválido '{line_txt}' no arquivo '{block_name}' (não use '= valor' em campos de registro).",
                            file=sys.stderr,
                        )
                        sys.exit(1)

                    fields.append(
                        {
                            "name": mf.group("name").upper(),
                            "dtype": mf.group("dtype").lower(),
                            "size": int(mf.group("size")),
                            "dec": int(mf.group("dec")) if mf.group("dec") else 0,
                        }
                    )

                if not fields:
                    print(
                        f"❌ Erro em {prog_id}.cbl: O arquivo '{block_name}' precisa declarar ao menos um campo de registro.",
                        file=sys.stderr,
                    )
                    sys.exit(1)

                _, conn_decl = register_and_format_var(
                    "working",
                    "01",
                    conn_info["name"],
                    conn_info["dtype"],
                    conn_info["size"],
                    0,
                    f'"{conn_info["path"]}"',
                )
                hoisted["working"].append(conn_decl + "\n")
                hoisted["working"].append(f"01 DINO_EOF_{file_u} PIC 9(1) VALUE 0.\n")

                file_controls.append(f"SELECT {file_u} ASSIGN TO {conn_info['name']}\n")
                file_controls.append("ORGANIZATION IS LINE SEQUENTIAL.\n")

                hoisted["file"].append(f"FD {file_u}.\n")
                hoisted["file"].append(f"01 {file_u}_REC.\n")
                for fld in fields:
                    norm_t = normalize_dtype(fld["dtype"])
                    dec_suffix = f", {fld['dec']}" if fld["dec"] else ""
                    VAR_TYPES[fld["name"]] = {
                        "dtype": norm_t,
                        "size": fld["size"],
                        "dec": fld["dec"],
                        "raw_type": f"{fld['dtype']}({fld['size']}{dec_suffix})",
                    }
                    if norm_t == "string":
                        STRING_VARS.add(fld["name"])
                    pic = build_pic(norm_t, fld["size"], fld["dec"])
                    hoisted["file"].append(f"05 {fld['name']} {pic}.\n")

                declared_files[file_u] = {
                    "raw_name": block_name,
                    "conn_var": conn_info["name"],
                    "path": conn_info["path"],
                    "rec_name": f"{file_u}_REC",
                }

                i = j + 1
                continue
            else:
                if func_closed:
                    in_other_para = True

        cleaned_lines.append(raw_lines[i])
        i += 1

    return cleaned_lines, declared_files



# --- Pipeline Principal de Transpilação ---
def main():
    with open(in_path, "r", encoding="utf-8") as f:
        raw = f.readlines()

    raw = strip_block_comments(raw)

    is_module = prog_id != "Main"
    module_params = []
    imported_modules = {}

    # 1. Processa todos os imports do arquivo antes de validar assinatura/corpo
    filtered_raw = []
    for line in raw:
        s = line.strip()
        m_imp = IMPORT_RE.match(s)
        if m_imp:
            imp_path = m_imp.group(1)
            mod_name, mod_contract = inspect_module_contract(imp_path)
            imported_modules[mod_name] = mod_contract
            continue
        filtered_raw.append(line)

    raw = filtered_raw
    code_only = [
        l.strip() for l in raw
        if l.strip() and not l.strip().startswith("*")
    ]

    if not is_module:
        if not any(re.match(r"^Main\s*\(\s*\)\.$", l) for l in code_only):
            print(
                "❌ Erro em Main.cbl: A função obrigatória 'Main().' (com M maiúsculo e parênteses) não foi encontrada.",
                file=sys.stderr,
            )
            sys.exit(1)
    else:
        if not prog_id[0].isupper():
            print(
                f"❌ Erro: O arquivo '{prog_id}.cbl' deve iniciar com letra maiúscula.",
                file=sys.stderr,
            )
            sys.exit(1)
        if not code_only:
            print(
                f"❌ Erro em {prog_id}.cbl: Arquivo de função vazio.",
                file=sys.stderr,
            )
            sys.exit(1)
        module_params = parse_signature_line(code_only[0], prog_id)
        if module_params is None:
            print(
                f"❌ Erro em {prog_id}.cbl: Assinatura obrigatória '{prog_id}(...).' não encontrada.",
                file=sys.stderr,
            )
            sys.exit(1)

    hoisted = {"file": [], "working": [], "local": [], "link": []}
    file_controls = []
    raw, declared_files = extract_file_blocks(raw, prog_id, hoisted, file_controls)
    body = []
    div = None

    func_declared = False
    in_main_block = False
    in_func_block = False
    func_closed = False
    in_para_block = False
    current_para = ""
    para_has_body = False
    has_stop_run = False
    declared_paragraphs = set()

    # 2. Leitura de função única, parágrafos internos, variáveis e hoisting
    for line in raw:
        s = line.strip()
        u = s.upper()

        if not s or s.startswith("*"):
            body.append(s + "\n" if s else line)
            continue

        # Detecta assinatura de função Nome(...)
        m_sig = FUNC_SIG_RE.match(s)
        if m_sig:
            fn_name = m_sig.group(1)
            if not fn_name[0].isupper():
                print(
                    f"❌ Erro em {prog_id}.cbl: Funções devem iniciar com letra maiúscula ('{fn_name[0].upper() + fn_name[1:]}()').",
                    file=sys.stderr,
                )
                sys.exit(1)
            if func_declared:
                print(
                    f"❌ Erro em {prog_id}.cbl: Apenas uma função pública ('{prog_id}') é permitida por arquivo. Use parágrafos internos ('nome.') e 'run nome' para subdividir a lógica.",
                    file=sys.stderr,
                )
                sys.exit(1)

            func_declared = True
            if not is_module:
                if m_sig.group(2).strip():
                    print(
                        "❌ Erro em Main.cbl: 'Main().' não recebe parâmetros.",
                        file=sys.stderr,
                    )
                    sys.exit(1)
                body.append("MAIN.\n")
                in_main_block = True
            else:
                for p in module_params:
                    VAR_TYPES[p["name"]] = p
                    if p["dtype"] == "string":
                        STRING_VARS.add(p["name"])
                    pic = build_pic(p["dtype"], p["size"], p["dec"])
                    hoisted["link"].append(f"01 {p['name']} {pic}.\n")
                if module_params:
                    using_list = " ".join(p["name"] for p in module_params)
                    body.append(f"PROCEDURE DIVISION USING {using_list}.\n")
                else:
                    body.append("PROCEDURE DIVISION.\n")
                in_func_block = True
            continue

        # Fechamento de bloco com '.' isolado
        if s == ".":
            if in_main_block:
                if not has_stop_run:
                    body.append("STOP RUN.\n")
                    has_stop_run = True
                in_main_block = False
                func_closed = True
                continue
            if in_func_block:
                body.append("GOBACK.\n")
                in_func_block = False
                func_closed = True
                continue
            if in_para_block:
                if not para_has_body:
                    body.append("CONTINUE.\n")
                in_para_block = False
                continue
            print(
                f"❌ Erro em {prog_id}.cbl: Ponto '.' isolado inesperado fora de um bloco.",
                file=sys.stderr,
            )
            sys.exit(1)

        # STOP RUN explícito dentro da Main
        if not is_module and re.match(r"^stop\s+run\.?$", s, re.IGNORECASE):
            body.append("STOP RUN.\n")
            has_stop_run = True
            continue

        # Cabeçalho de parágrafo interno: nomeparagrafo.
        if (
            re.match(r"^[A-Za-z][A-Za-z0-9_-]*\.$", s)
            and not any(u.startswith(k) for k in AREA_A)
            and not u.startswith(("END-", "EXIT", "STOP", "GOBACK", "CONTINUE"))
        ):
            if s[0].isupper():
                print(
                    f"❌ Erro em {prog_id}.cbl: Parágrafos internos devem iniciar com letra minúscula ('{s[0].lower() + s[1:]}'), e funções usam parênteses ('{s[:-1]}().').",
                    file=sys.stderr,
                )
                sys.exit(1)
            if in_main_block or in_func_block:
                print(
                    f"❌ Erro em {prog_id}.cbl: Feche o bloco '{prog_id}().' com '.' isolado antes de declarar o parágrafo '{s}'.",
                    file=sys.stderr,
                )
                sys.exit(1)
            if in_para_block:
                print(
                    f"❌ Erro em {prog_id}.cbl: Feche o parágrafo '{current_para}.' com '.' isolado antes de declarar '{s}'.",
                    file=sys.stderr,
                )
                sys.exit(1)

            para_raw = s[:-1]
            para_u = para_raw.upper()
            declared_paragraphs.add(para_u)
            in_para_block = True
            current_para = para_raw
            para_has_body = False
            body.append(f"{para_u}.\n")
            continue

        s = re.sub(
            r"\bCALL\s+([\"'])([A-Za-z0-9_-]+)\1",
            lambda m: f"CALL {m.group(1)}{m.group(2).upper()}{m.group(1)}",
            s,
            flags=re.IGNORECASE,
        )
        u = s.upper()

        if u.startswith("IDENTIFICATION DIVISION"):
            div = "ID"
        elif u.startswith("ENVIRONMENT DIVISION"):
            div = "ENV"
        elif u.startswith("DATA DIVISION"):
            div = "DATA"
        elif u.startswith("PROCEDURE DIVISION"):
            div = "PROC"

        if re.search(r"=\s*file\s*\(", s, re.IGNORECASE):
                    print(
                        f"❌ Erro em {prog_id}.cbl: 'file(...)' deve ser declarado dentro de um bloco de arquivo abaixo da função.",
                        file=sys.stderr,
                    )
                    sys.exit(1)


        # Declaração combinada com input: nome varchar(20) = input("Prompt: ")
        m_var_in = VAR_INPUT_RE.match(s)
        if m_var_in:
            scope = (m_var_in.group("scope") or "working").lower()
            level = m_var_in.group("level") or "01"
            name = m_var_in.group("name").upper()
            dtype = m_var_in.group("dtype").lower()
            size = int(m_var_in.group("size"))
            dec = int(m_var_in.group("dec")) if m_var_in.group("dec") else 0
            prompt = m_var_in.group("prompt")

            scope, decl = register_and_format_var(scope, level, name, dtype, size, dec)
            hoisted[scope].append(decl + "\n")
            if prompt:
                body.append(f"DISPLAY {prompt} WITH NO ADVANCING\n")
            body.append(f"ACCEPT {name}\n")
            if in_para_block:
                para_has_body = True
            continue

        # Declaração de variável padrão
        m = VAR_RE.match(s)
        if m:
            scope, decl = parse_var(m)
            if div == "DATA" and m.group("scope") is None:
                body.append(decl + "\n")
            else:
                hoisted[scope].append(decl + "\n")
            continue

        if in_para_block:
            para_has_body = True
        body.append(s + "\n")

    if in_para_block:
        print(
            f"❌ Erro em {prog_id}.cbl: Feche o parágrafo '{current_para}.' com '.' isolado.",
            file=sys.stderr,
        )
        sys.exit(1)

    if is_module and not func_closed:
        print(
            f"❌ Erro em {prog_id}.cbl: Feche o bloco '{prog_id}().' com '.' isolado.",
            file=sys.stderr,
        )
        sys.exit(1)

    if not is_module and not has_stop_run:
        body.append("STOP RUN.\n")

    #body = expand_sql_conditionals(body, prog_id, declared_paragraphs)
    body = expand_sql_conditionals(body, prog_id, declared_paragraphs, declared_files)

    # Blindagem de imutabilidade dentro de módulos (proíbe alterar parâmetros sem 'out')
    if is_module and module_params:
        readonly_vars = {p["name"] for p in module_params if not p["out"]}
        for b_line in body:
            st = b_line.strip()
            if st.startswith("*"):
                continue
            m_mut = re.match(
                r"^(?:MOVE\s+.+?\s+TO|COMPUTE|ADD\s+.+?\s+TO|SUBTRACT\s+.+?\s+FROM|ACCEPT)\s+([A-Z0-9_-]+)",
                st,
                re.IGNORECASE,
            )
            if m_mut and m_mut.group(1).upper() in readonly_vars:
                v_err = m_mut.group(1).lower()
                print(
                    f"❌ Erro de Imutabilidade em {prog_id}.cbl: O parâmetro '{v_err}' é somente leitura. Use 'out' na assinatura para alterá-lo.",
                    file=sys.stderr,
                )
                sys.exit(1)

    # Validação e expansão de chamadas de funções externas NomeFuncao(...)
    validated_body = []
    open_blocks = 0

    for b_line in body:
        st = b_line.strip()
        up = st.upper()

        if not st.startswith("*"):
            if re.match(r"^(?:IF\b|EVALUATE\b|PERFORM\s+(?:VARYING\b|UNTIL\b|[A-Z0-9_-]+\s+TIMES\b))", up):
                open_blocks += 1
            elif up in ("END-IF", "END-EVALUATE", "END-PERFORM"):
                open_blocks = max(0, open_blocks - 1)

        stmt_end = "" if open_blocks > 0 else "."

        m_call = re.match(r"^([A-Za-z][A-Za-z0-9_-]*)\s*\(([^)]*)\)\.?$", st)
        if m_call:
            fn_called = m_call.group(1)

            if fn_called[0].islower():
                if fn_called.upper() in declared_paragraphs:
                    print(
                        f"❌ Erro em {prog_id}.cbl: Use 'run {fn_called}' para executar o parágrafo interno (parênteses '()' são exclusivos de funções importadas em maiúsculo).",
                        file=sys.stderr,
                    )
                else:
                    print(
                        f"❌ Erro em {prog_id}.cbl: Funções externas devem iniciar com letra maiúscula ('{fn_called[0].upper() + fn_called[1:]}()').",
                        file=sys.stderr,
                    )
                sys.exit(1)

            if fn_called not in imported_modules:
                print(
                    f"❌ Erro em {prog_id}.cbl: Função '{fn_called}' chamada sem 'import \".../{fn_called}.cbl\"'.",
                    file=sys.stderr,
                )
                sys.exit(1)

            expected_params = imported_modules[fn_called]
            raw_args = [a.strip() for a in m_call.group(2).split(",") if a.strip()]

            if len(raw_args) != len(expected_params):
                print(
                    f"❌ Erro em {fn_called}(): esperados {len(expected_params)} argumentos, mas recebidos {len(raw_args)}.",
                    file=sys.stderr,
                )
                sys.exit(1)

            using_parts = []
            for idx, (arg, param) in enumerate(zip(raw_args, expected_params), start=1):
                arg_u = arg.upper()
                is_var = re.match(r"^[A-Z][A-Z0-9_-]*$", arg_u) and arg_u in VAR_TYPES

                if param["out"] and not is_var:
                    print(
                        f"❌ Erro em {fn_called}(): argumento {idx} ('out {param['name'].lower()}') exige uma variável mutável.",
                        file=sys.stderr,
                    )
                    sys.exit(1)

                if is_var:
                    v_info = VAR_TYPES[arg_u]
                    if (
                        v_info["dtype"] != param["dtype"]
                        or v_info["size"] != param["size"]
                        or v_info["dec"] != param["dec"]
                    ):
                        print(
                            f"❌ Erro de Tipo/Tamanho em {fn_called}(): argumento {idx} ('{arg}') é {v_info['raw_type']}, mas esperado {param['raw_type']}.",
                            file=sys.stderr,
                        )
                        sys.exit(1)

                mode = "BY REFERENCE" if param["out"] else "BY CONTENT"
                using_parts.append(f"{mode} {arg_u if is_var else arg}")

            if using_parts:
                validated_body.append(
                    f'CALL "{fn_called.upper()}" USING {" ".join(using_parts)}{stmt_end}\n'
                )
            else:
                validated_body.append(f'CALL "{fn_called.upper()}"{stmt_end}\n')
            continue

        validated_body.append(b_line)
    body = validated_body

    # 3. Injeção automática da PROCEDURE DIVISION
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

    # Garante ponto final antes de transições de parágrafo e no fim do programa
    normalized_proc = []
    for l in body:
        st = l.strip()
        up = st.upper()
        if (
            re.match(r"^[A-Z0-9_-]+\.$", up)
            and not any(up.startswith(k) for k in AREA_A)
            and not up.startswith(("END-", "EXIT", "STOP", "GOBACK", "CONTINUE"))
        ):
            ensure_trailing_period(normalized_proc)
        normalized_proc.append(l)
    ensure_trailing_period(normalized_proc)
    body = normalized_proc

    # 4. Injeção automática da DATA DIVISION e suas seções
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

        #sections = [
        #    ("working", "WORKING-STORAGE SECTION."),
        #    ("local", "LOCAL-STORAGE SECTION."),
        #    ("link", "LINKAGE SECTION."),
        #]

        sections = [
            ("file", "FILE SECTION."),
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


# 4.5 Injeção automática da ENVIRONMENT DIVISION / FILE-CONTROL
    if file_controls:
        target_idx = next(
            (
                i
                for i, l in enumerate(body)
                if not l.strip().startswith("*")
                and l.strip().upper().startswith(("DATA DIVISION", "PROCEDURE DIVISION"))
            ),
            len(body),
        )
        env_block = [
            "ENVIRONMENT DIVISION.\n",
            "INPUT-OUTPUT SECTION.\n",
            "FILE-CONTROL.\n",
        ] + file_controls
        body = body[:target_idx] + env_block + body[target_idx:]


    # 5. Injeção automática da IDENTIFICATION DIVISION
    has_id = any(
        not l.strip().startswith("*") and "IDENTIFICATION DIVISION" in l.upper()
        for l in body
    )
    if not has_id:
        body = [
            "IDENTIFICATION DIVISION.\n",
            f"PROGRAM-ID. {prog_id.upper()}.\n",
        ] + body

    # 6. Formatação final e gravação do arquivo transpilado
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

Main().
    DISPLAY "${msg} | Idade: ${idade}"
.
EOC
        echo "✅ Criado: Main.cbl"
    fi

    echo "✅ Criado: src/ e build/"
}

cmd_build() {
    local target_arg=""
    for arg in "$@"; do
        if [ "$arg" = "--keep" ]; then
            KEEP_TEMP=1
        elif [ -z "$target_arg" ]; then
            target_arg="$arg"
        fi
    done

    local target_file
    target_file="$(resolve_target_file "$target_arg")" || exit 1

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

    mkdir -p "$PROJECT_DIR/build"
    rm -rf "$PROJECT_DIR/build/.transpiled"

    TRANSPILE_DIR="$(mktemp -d "$PROJECT_DIR/build/.dino_tmp.XXXXXX")"
    trap cleanup_transpile_dir EXIT INT TERM

    echo "🦖 Transpilando '$main_base' -> build/$bin_name"
    transpile_file "$target_file" "$TRANSPILE_DIR/$main_base" "$bin_name" "$PROJECT_DIR" || exit 1

    local SRC_FILES=()
    local SEEN_MODS=()
    local rel_path
    local base
    local mod_id
    local seen

    while IFS= read -r -d '' f; do
        if [ ! -s "$f" ] || ! grep -q "[^[:space:]]" "$f"; then
            echo "⚠️  Ignorando arquivo vazio: ${f#$PROJECT_DIR/}"
            continue
        fi

        rel_path="${f#$PROJECT_DIR/}"
        base="$(basename "$f")"
        mod_id="${base%.cbl}"

        for seen in "${SEEN_MODS[@]}"; do
            if [ "${seen,,}" = "${mod_id,,}" ]; then
                echo "❌ Erro: Módulo duplicado '$mod_id' encontrado em '$rel_path'. Os nomes dos arquivos de função devem ser únicos no projeto." >&2
                exit 1
            fi
        done
        SEEN_MODS+=("$mod_id")

        mkdir -p "$TRANSPILE_DIR/$(dirname "$rel_path")"
        transpile_file "$f" "$TRANSPILE_DIR/$rel_path" "$mod_id" "$PROJECT_DIR" || exit 1
        SRC_FILES+=("$TRANSPILE_DIR/$rel_path")
    done < <(
        find "$PROJECT_DIR" \
            \( -path "$PROJECT_DIR/build" -o -path "*/.*" \) -prune -o \
            -type f -name "*.cbl" ! -path "$PROJECT_DIR/Main.cbl" -print0
    )

    echo "⚙️  Compilando com GnuCOBOL (cobc)..."
    if cobc -x -fstatic-call "$TRANSPILE_DIR/$main_base" "${SRC_FILES[@]}" -o "$TRANSPILE_DIR/$bin_name"; then
        mv -f "$TRANSPILE_DIR/$bin_name" "$output_bin"
        if [ "$KEEP_TEMP" -eq 1 ]; then
            echo "📁 Cache mantido em: ${TRANSPILE_DIR#$PROJECT_DIR/}"
        fi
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
    build) shift; cmd_build "$@" ;;
    run)   cmd_run "$2" ;;
    *)     echo "🦖 Dino COBOL CLI | Uso: dino <init|build|run> [--keep]" && exit 1 ;;
esac
