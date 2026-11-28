cat << 'EOF' > README.md
# 🦖 Dino COBOL

Um micro-framework e transpilador de **Syntactic Sugar** para **GnuCOBOL**, projetado para escrever COBOL moderno sem boilerplate, com tipagem estilo SQL, template strings estilo JavaScript e compilação estática para binários nativos em C/ELF.

## ✨ Recursos

- **Zero Divisions obrigatórias:** Esqueça `IDENTIFICATION DIVISION`, `DATA DIVISION` e `PROCEDURE DIVISION` no início dos arquivos.
- **Formatação Livre (72 colunas automáticas):** Escreva sem contar margens (Área A / Área B). O transpilador ajusta indentação e quebra linhas longas (inclusive strings literais com continuação `-`).
- **Tipagem Estilo SQL + Hoisting de Memória:** Declare variáveis em qualquer lugar do código (`varchar`, `number`, `snumber`) com escopos `working` (padrão), `local` (`LOCAL-STORAGE`) e `link` (`LINKAGE`).
- **Template Strings + Auto-TRIM:** Use `"Ola ${nome}, idade: ${idade}"` no `DISPLAY` com remoção automática de espaços à direita (`FUNCTION TRIM`) para strings.
- **Linkagem Estática (`-fstatic-call`):** Módulos em `src/` são embutidos diretamente no binário final em `build/`, sem latência de busca dinâmica em tempo de execução.

---

## 📦 Pré-requisitos

- Linux / macOS / WSL
- **GnuCOBOL** (`cobc`)
- **Python 3**

No Debian / Ubuntu:
```bash
sudo apt install gnucobol python3
```

---

## 🚀 Instalação

```bash
git clone https://github.com
cd dino-cobol
./install.sh
```

---

## 🛠️ Uso da CLI

```bash
dino init              # Cria estrutura padrão (main.cbl, src/, build/)
dino build [arquivo]   # Transpila e compila o projeto para build/
dino run   [arquivo]   # Executa o binário já compilado em build/
```

---

## 💻 Exemplo de Código

### `main.cbl`
```cobol
INICIO.
    dev varchar(30) = "Kayo"
    salario number(6, 2) = 3500.00
    bonus number(6, 2) = 0

    DISPLAY "Dev: \${dev} | Base: R\$ \${salario}"
    CALL "bonus" USING salario bonus
    DISPLAY "Bonus: R\$ \${bonus}"
    STOP RUN.
```

### `src/bonus.cbl`
```cobol
USING p_salario p_resultado.
    link p_salario number(6, 2)
    link p_resultado number(6, 2)
    local taxa number(1, 2) = 0.20

    COMPUTE p_resultado = p_salario * taxa
    GOBACK.
```
EOF
