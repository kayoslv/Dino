cat << 'EOF' > README.md
# 🦖 Dino COBOL

**Dino COBOL** é um micro-framework, CLI e transpilador de *Syntactic Sugar* para **GnuCOBOL**. Ele elimina o *boilerplate* histórico e a rigidez posicional do COBOL clássico, permitindo escrever código limpo com tipagem estilo SQL, controle de fluxo moderno, interpolação de strings estilo JavaScript e compilação estática direta para binários nativos em C/ELF.

---

## 🏗️ Arquitetura de Compilação

O Dino atua como uma camada de pré-processamento e transpilação que garante compatibilidade estrita com o padrão fixo COBOL (colunas 7 a 72), descendo até código de máquina nativo:

```text
[ Código Dino (.cbl) ]  ──▶  (dino transpilador)  ──▶  [ COBOL Fixo ANSI (col. 7-72) ]
                                                                     │
[ Binário ELF Nativo ]  ◀──     (gcc + ld)        ◀──     (cobc -fstatic-call)
```

- **Precisão Decimal Exata:** Mantém a aritmética decimal de ponto fixo nativa do COBOL (sem erros de ponto flutuante binário).
- **Zero Latência de Módulos:** Todos os subprogramas em `src/` são embutidos no executável único via `-fstatic-call`.

---

## 📦 Pré-requisitos e Ferramentas Necessárias

Para rodar o Dino COBOL, você precisa de um ambiente Unix-like (Linux, macOS ou WSL) com:

1. **Bash (`>= 4.0`)**: Orquestração da CLI e gerenciamento de build.
2. **Python 3 (`>= 3.8`)**: Motor de análise léxica, hoisting de memória e formatação posicional.
3. **GnuCOBOL (`cobc`) + GCC**: Compilador COBOL-para-C e linker nativo.

### Instalação das dependências (Debian / Ubuntu):
```bash
sudo apt update
sudo apt install gnucobol python3 build-essential
```

---

## 🚀 Instalação da CLI

1. Coloque o executável `dino.sh` no diretório de binários do usuário e dê permissão de execução:
   ```bash
   mkdir -p ~/.local/bin
   cp dino.sh ~/.local/bin/dino
   chmod +x ~/.local/bin/dino
   ```
2. Garanta que `~/.local/bin` esteja no seu `PATH` (adicione ao `~/.bashrc` se necessário):
   ```bash
   export PATH="HOME/.local/bin:PATH"
   ```

---

## 🛠️ Comandos do Framework

| Comando | Descrição |
| :--- | :--- |
| `dino init` | Inicializa a estrutura padrão do projeto (`Main.cbl`, `src/` e `build/`). |
| `dino build` | Transpila `Main.cbl` e todos os módulos de `src/*.cbl` para `build/.transpiled/`, compilando o binário estático final em `build/Main`. |
| `dino run` | Executa o binário compilado `build/Main`. |

---

## 📐 Regras Estruturais do Projeto

Para manter a organização e evitar ambiguidade nos projetos, o Dino impõe regras estritas de arquitetura:

1. **Ponto de Entrada Obrigatório (`Main.cbl`):**
   - A raiz do projeto **deve** conter um arquivo chamado exatamente `Main.cbl` (com `M` maiúsculo).
2. **Parágrafo Principal Obrigatório (`Main.`):**
   - O arquivo `Main.cbl` **deve** declarar o parágrafo de entrada `Main.` (com `M` maiúsculo) e encerrar o fluxo principal com `stop run.` (ou `STOP RUN.`).
3. **Delimitador de Parágrafos/Funções (`.`):**
   - Cada parágrafo auxiliar começa com `nome_funcao.` e encerra com um ponto final isolado `.` na última linha para evitar queda de fluxo (*fall-through*).
4. **Zero Divisions Obrigatórias:**
   - Você não precisa escrever `IDENTIFICATION DIVISION`, `PROGRAM-ID`, `DATA DIVISION` ou `PROCEDURE DIVISION`. O transpilador injeta todas na ordem oficial ANSI.
5. **Formatação Livre (72 Colunas Automáticas):**
   - Escreva com qualquer indentação (espaços ou tabs). O Dino alinha automaticamente Área A (coluna 8), Área B (coluna 12), comentários (`*>` -> coluna 7 `*`) e quebra linhas acima de 72 caracteres (inclusive strings literais com continuação `-` na coluna 7).

---

## 📖 Guia Completo da Sintaxe Dino COBOL

### 1. Declaração de Variáveis (Estilo SQL + Hoisting)
Variáveis podem ser declaradas **em qualquer lugar do código** (inclusive dentro de `Main.` ou de parágrafos). O Dino realiza o *hoisting* automático para a seção correta da `DATA DIVISION`.

| Sintaxe Dino | Escopo COBOL | Tipo / Equivalente | Exemplo |
| :--- | :--- | :--- | :--- |
| `nome varchar(N)` *(ou `string`, `str`, `char`)* | `WORKING-STORAGE` | Texto de `N` bytes (`PIC X(N)`) | `nome varchar(30) = "Kayo"` |
| `idade number(N)` *(ou `num`, `int`, `decimal`)* | `WORKING-STORAGE` | Inteiro sem sinal (`PIC 9(N)`) | `idade number(3) = 20` |
| `salario number(I, D)` | `WORKING-STORAGE` | Decimal fixo (`PIC 9(I)V9(D)`) | `salario number(6, 2) = 3500.50` |
| `saldo snumber(I, D)` *(ou `snum`)* | `WORKING-STORAGE` | Decimal com sinal +/- (`PIC S9(I)V9(D)`) | `saldo snumber(4, 2) = -50.25` |
| `local <var> <tipo>` | `LOCAL-STORAGE` | Memória alocada e reinicializada por chamada | `local taxa number(1, 2) = 0.15` |
| `link <var> <tipo>` | `LINKAGE SECTION` | Parâmetro recebido via `CALL ... USING` | `link p_valor number(6, 2)` |

> **Nota:** Variáveis com escopo `link` ignoram valores iniciais (`= ...`) automaticamente, respeitando a especificação do COBOL.

---

### 2. Atribuição e Operadores Matemáticos
Esqueça `MOVE ... TO` e `COMPUTE` para operações cotidianas:

```cobol
nome = "Kayo"               *> Transpila para: MOVE "Kayo" TO NOME.
idade = 20                  *> Transpila para: MOVE 20 TO IDADE.
total = (preco * qtd) + 10  *> Transpila para: COMPUTE TOTAL = (PRECO * QTD) + 10.

contador++                  *> Transpila para: ADD 1 TO CONTADOR.
contador--                  *> Transpila para: SUBTRACT 1 FROM CONTADOR.
total += 50                 *> Transpila para: ADD 50 TO TOTAL.
saldo -= 20                 *> Transpila para: SUBTRACT 20 FROM SALDO.
```

---

### 3. Entrada e Saída (I/O) com Template Strings e Auto-TRIM

#### Saída (`DISPLAY` + `${var}` estilo JavaScript)
Qualquer variável interpolada com `${var}` dentro de um `DISPLAY` é automaticamente expandida. Se a variável for do tipo texto (`varchar`/`string`), o Dino envolve-a em `FUNCTION TRIM(VAR TRAILING)` para remover espaços vazios à direita:

```cobol
display "Nome: nome, idade: {idade}"
*> Transpila para: DISPLAY "Nome: " FUNCTION TRIM(NOME TRAILING) ", idade: " IDADE
```

#### Entrada (`input`)
Suporta três formatos limpos para leitura via teclado:
```cobol
nome = input("Informe seu nome: ")   *> Exibe prompt na mesma linha (WITH NO ADVANCING) e lê NOME
input "Informe sua idade: " idade    *> Sintaxe alternativa sem '='
input cidade                         *> Equivalente direto a ACCEPT CIDADE
```

---

### 4. Condicionais (Estilo SQL)

#### Estrutura `if / else if / else / end`
Aceita tanto operadores SQL (`=`, `<>`, `AND`, `OR`) quanto modernos (`==`, `!=`, `&&`, `||`):
```cobol
if idade >= 18 && ativo == "S" then
    display "Acesso liberado"
else if idade >= 16 then
    display "Acesso parcial"
else
    display "Acesso negado"
end
```

#### Estrutura `case / when / else / end`
Transpila diretamente para `EVALUATE TRUE`:
```cobol
case
    when salario >= 8000 then
        display "Faixa Senior"
    when salario >= 4000 then
        display "Faixa Pleno"
    else
        display "Faixa Junior"
end
```

---

### 5. Laços de Repetição

#### Loop `for` (Estilo C/JavaScript)
```cobol
for (i = 1; i <= 10; i++)
    display "Iteracao: \${i}"
end
```
*(Suporta `i++`, `i--`, `i += N`, `i -= N`, além de `break` e `continue`.)*

#### Loop `while` (Condição Direta)
```cobol
while contador <= 5 do
    display "Contador: \${contador}"
    contador++
end
```

#### Loop `repeat` (Contagem Fixa)
```cobol
repeat 3 times
    display "Executando..."
end
```

---

### 6. Chamada de Funções Internas e Módulos Externos (`src/`)

- **Parágrafos Locais (`run`):**
  ```cobol
  run validar_dados    *> Transpila para: PERFORM VALIDAR_DADOS
  ```
- **Módulos Externos em `src/*.cbl` (`CALL` + `USING`):**
  No subprograma (`src/bonus.cbl`), inicie diretamente com `USING`:
  ```cobol
  USING p_salario p_bonus.
      link p_salario number(6, 2)
      link p_bonus number(6, 2)
      local taxa number(1, 2) = 0.20

      p_bonus = p_salario * taxa
      GOBACK.
  ```
  No `Main.cbl`, invoque normalmente (o Dino normaliza o nome do módulo para maiúsculo para o linker estático):
  ```cobol
  CALL "bonus" USING salario bonus_calc
  ```

---

## 💻 Exemplo Completo de Projeto

### `Main.cbl`
```cobol
Main.
    nome varchar(30)
    idade number(3)

    run formulario
    run verificar_acesso
    run exibir_resumo
stop run.

formulario.
    nome = input("Digite seu nome: ")
    idade = input("Digite sua idade: ")
.

verificar_acesso.
    if idade < 18 then
        display "Status: Menor de idade"
    else
        display "Status: Maior de idade"
    end
.

exibir_resumo.
    display "Usuario: \({nome} \vert{} Idade:\){idade} anos"
.
```

### `Main.cbl`
```cobol
Main.
    *> 1 variavel de cada tipo construido
    nome varchar(30)
    idade number(3)
    salario number(6, 2)
    saldo_extra snumber(5, 2) = -120.50

    *> Variaveis auxiliares de controle
    i number(2) = 1
    contador number(2) = 1
    total_bonus number(6, 2) = 0

    run ler_dados
    run avaliar_perfil
    run rodar_lacos
    run exibir_resumo
stop run.

ler_dados.
    nome = input("Digite seu nome: ")
    idade = input("Digite sua idade: ")
    salario = input("Digite seu salario (ex: 3500.50): ")
.

avaliar_perfil.
    *> Condicional IF / ELSE IF / ELSE estilo SQL
    if idade >= 18 && salario >= 3000.00 then
        display "Status: ${nome} aprovado para linha VIP!"
    else if idade >= 18 then
        display "Status: ${nome} aprovado para conta padrao."
    else
        display "Status: Menor de idade (${idade} anos)."
    end

    *> Condicional CASE / WHEN estilo SQL
    case
        when salario >= 7000.00 then
            display "Faixa Salarial: Senior"
        when salario >= 3000.00 then
            display "Faixa Salarial: Pleno"
        else
            display "Faixa Salarial: Junior"
    end
.

rodar_lacos.
    *> 1. Loop FOR estilo C/JS
    for (i = 1; i <= 3; i++)
        total_bonus += 100.00
        display "Ciclo FOR #${i} | Bonus acumulado: R$ ${total_bonus}"
    end

    *> 2. Loop WHILE direto
    while contador <= 2 do
        display "Verificacao WHILE #${contador}"
        contador++
    end

    *> 3. Loop REPEAT fixo
    repeat 2 times
        display ">> Auditoria concluida!"
    end
.

exibir_resumo.
    salario = salario + total_bonus
    display "----------------------------------------"
    display "Resumo Final -> Dev: ${nome} | Idade: ${idade}"
    display "Salario + Bonus: R$ ${salario} | Ajuste (snumber): R$ ${saldo_extra}"
    display "----------------------------------------"
.

´´´
EOF
