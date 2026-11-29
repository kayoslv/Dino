# 🦖 Dino COBOL

**Dino COBOL** é uma linguagem de alto nível (*transpiled*), CLI e micro-framework construído sobre o **GnuCOBOL**. Ele elimina o *boilerplate* histórico, a rigidez posicional das colunas e a verbosidade do COBOL clássico, oferecendo tipagem estilo SQL, contratos de módulos com verificação estática de tipos e imutabilidade, controle de fluxo moderno, interpolação de strings e compilação nativa para binários ELF via C/GCC.

---

## 📑 Índice

1. [Arquitetura e Pipeline de Compilação](#-arquitetura-e-pipeline-de-compilação)
2. [Pré-requisitos e Instalação](#-pré-requisitos-e-instalação)
3. [Comandos da CLI](#-comandos-da-cli)
4. [Arquitetura de Projeto e Regras Estritas](#-arquitetura-de-projeto-e-regras-estritas)
5. [Comentários e Formatação Automática](#-comentários-e-formatação-automática)
6. [Sistema de Tipos, Escopos e Hoisting](#-sistema-de-tipos-escopos-e-hoisting)
7. [Entrada e Saída (I/O) e Template Strings](#-entrada-e-saída-io-e-template-strings)
8. [Atribuições e Operadores Matemáticos](#-atribuições-e-operadores-matemáticos)
9. [Estruturas de Controle (Condicionais e Laços)](#-estruturas-de-controle-condicionais-e-laços)
10. [Funções Externas, Contratos e Imutabilidade (`out`)](#-funções-externas-contratos-e-imutabilidade-out)
11. [Parágrafos Internos e Fluxo Local (`run`)](#-parágrafos-internos-e-fluxo-local-run)
12. [Exemplos Completos de Projetos](#-exemplos-completos-de-projetos)
13. [Guarda-Corpos e Diagnósticos de Erro](#-guarda-corpos-e-diagnósticos-de-erro)

---

## 🏗️ Arquitetura e Pipeline de Compilação

O Dino COBOL funciona como um transpilador em duas etapas: converte a sintaxe moderna em **COBOL ANSI de formato fixo (colunas 7 a 72)** e aciona o `cobc` com linkagem estática (`-fstatic-call`) para produzir um único executável nativo independente.

```text
┌─────────────────────────┐
│  Código Fonte Dino      │  Main.cbl + src/**/*.cbl
│  (Sintaxe Limpa)        │
└────────────┬────────────┘
             │ 1. Análise léxica, validação de contratos e hoisting (1 arquivo por vez)
             ▼
┌─────────────────────────┐
│  Diretório Efêmero      │  build/.dino_tmp.XXXXXX/ (COBOL Fixo ANSI col. 7–72)
│  (Isolado do Dev)       │
└────────────┬────────────┘
             │ 2. Compilação C/ELF estática (cobc -x -fstatic-call)
             ▼
┌─────────────────────────┐
│  Binário Nativo Único   │  build/Main  (pasta temporária é destruída no EXIT)
└─────────────────────────┘
```

### Destaques da Engenharia de Build
* **Build Efêmero e Limpo (`mktemp -d` + `trap`):** Durante o `dino build`, o transpilador cria um diretório temporário oculto (`build/.dino_tmp.XXXXXX`), transpila um arquivo por vez para manter o consumo de memória baixo e, ao terminar (com sucesso ou falha), remove automaticamente os arquivos intermediários via `trap ... EXIT INT TERM`. Apenas o binário final permanece em `build/`.
* **Saída Atômica:** O executável é gerado dentro da pasta temporária e movido para `build/Main` somente após a compilação concluir sem erros, evitando corromper um binário funcional anterior em caso de falha de sintaxe.
* **Binário Único Autossuficiente:** Todos os módulos importados de pastas e subpastas são embutidos no executável final via `-fstatic-call`, eliminando dependências externas em tempo de execução.
* **Precisão Decimal Exata:** Todo cálculo financeiro ou decimal utiliza aritmética de ponto fixo nativa do COBOL (`PIC 9` / `PIC S9`), sem imprecisões de ponto flutuante binário (`IEEE 754`).

---

## 📦 Pré-requisitos e Instalação

### Dependências do Sistema
* **Bash (`>= 4.0`)**: Orquestração da CLI, varredura de arquivos e gerenciamento de ciclo de vida do build.
* **Python 3 (`>= 3.8`)**: Motor de transpilação, parser de blocos, validação de tipos/imutabilidade e formatador posicional.
* **GnuCOBOL (`cobc`) + GCC**: Compilação do COBOL gerado para código de máquina nativo.

#### Instalação das dependências (Ubuntu / Debian):
```bash
sudo apt update
sudo apt install gnucobol python3 build-essential
```

### Instalação da CLI `dino`
1. Copie o `dino.sh` para seu diretório local de binários e dê permissão de execução:
   ```bash
   mkdir -p ~/.local/bin
   cp dino.sh ~/.local/bin/dino
   chmod +x ~/.local/bin/dino
   ```
2. Certifique-se de que `~/.local/bin` esteja no seu `PATH` (adicione ao `~/.bashrc` ou `~/.zshrc` se necessário):
   ```bash
   export PATH="$HOME/.local/bin:$PATH"
   ```

---

## 🛠️ Comandos da CLI

| Comando | Descrição |
| :--- | :--- |
| `dino init` | Cria a estrutura inicial do projeto na pasta atual (`Main.cbl`, `src/` e `build/`). |
| `dino build` | Varre recursivamente o projeto, transpila todos os módulos em um diretório temporário efêmero, compila o binário estático em `build/Main` e limpa os intermediários. |
| `dino build --keep` | Executa o build completo, mas preserva a pasta temporária `build/.dino_tmp.XXXXXX` para inspeção e depuração do COBOL gerado. |
| `dino run` | Executa o binário compilado `build/Main`. |

---

## 📐 Arquitetura de Projeto e Regras Estritas

Para impedir que projetos cresçam de forma desorganizada ou gerem colisões silenciosas de memória no COBOL, o Dino impõe convenções rígidas em tempo de transpilação:

```text
MeuProjeto/
├── Main.cbl                  <-- Ponto de entrada obrigatório (M maiúsculo)
├── build/
│   └── Main                  <-- Binário nativo gerado pelo dino build
└── src/
    ├── Print.cbl             <-- Módulo público Print().
    └── formularios/
        └── Form.cbl          <-- Módulo público Form(). em subpasta
```

### As 6 Regras Fundamentais
1. **Ponto de Entrada Obrigatório (`Main.cbl`):** A raiz do projeto deve conter o arquivo `Main.cbl` com a função principal `Main(). ... .` (sem parâmetros).
2. **Uma Função Pública por Arquivo:** Cada arquivo `.cbl` externo deve começar com **letra maiúscula** (ex: `Form.cbl`), ter nome único em todo o projeto e declarar **apenas uma** função pública com o mesmo nome *case-sensitive* do arquivo (`Form(). ... .`).
3. **Delimitador de Blocos (`.`):** Toda função (`Main().`, `Form().`) e todo parágrafo interno (`calcular.`) abre na assinatura e encerra com um ponto isolado `.` em sua própria linha.
4. **Proteção Automática contra Queda de Fluxo (*Fall-through*):**
   * Ao fechar `Main().` com `.`, o Dino injeta `STOP RUN.` automaticamente.
   * Ao fechar qualquer função externa (`Form().`) com `.`, o Dino injeta `GOBACK.` automaticamente.
   * Isso impede que a execução "escorregue" por acidente para os parágrafos internos declarados logo abaixo da função principal.
5. **Subdivisão Interna com Parágrafos (`run`):** Para quebrar a lógica interna dentro de um mesmo arquivo, declare quantos parágrafos internos quiser iniciando com **letra minúscula** (`validar. ... .`) e execute-os exclusivamente via `run validar`.
6. **Zero *Boilerplate* COBOL:** Não é necessário escrever `IDENTIFICATION DIVISION`, `PROGRAM-ID`, `DATA DIVISION`, `WORKING-STORAGE SECTION` ou `PROCEDURE DIVISION`. O transpilador injeta e organiza todas as divisões automaticamente.

---

## 💬 Comentários e Formatação Automática

### Comentários Suportados
* **Comentários de Bloco (`/* ... */`):** Funcionam na mesma linha do código (antes, no meio ou ao final), em múltiplas linhas e até aninhados (`/* ... /* ... */ ... */`). Sequências `/*` dentro de strings (`"/* texto */"`) são preservadas intactas.
  ```cobol
  Main().
      Print() /* Comentario inline na mesma linha do comando */
      /*
         Comentario de bloco
         em multiplas linhas
      */
  .
  ```
* **Comentários de Linha COBOL (`*>` ou `*`):** Quando usados no início de uma linha, são convertidos para `*` na coluna 7 e quebrados automaticamente a cada 64 caracteres para respeitar o limite ANSI.

### Alinhamento Posicional ANSI (Colunas 7–72)
Você pode indentar seu código livremente com espaços ou tabs. Na saída gerada:
* Divisões, seções, `PROGRAM-ID`, nomes de parágrafos e `MAIN.` são alinhados na **Área A** (coluna 8).
* Instruções executáveis e declarações de nível `01`–`49` são alinhadas na **Área B** (coluna 12).
* Linhas com mais de 72 caracteres são quebradas automaticamente; strings literais longas recebem o marcador de continuação `-` na coluna 7.

---

## 🧬 Sistema de Tipos, Escopos e Hoisting

No Dino COBOL, variáveis podem ser declaradas **em qualquer ponto do código** (inclusive dentro de `Main().`, funções ou parágrafos internos). O motor realiza o *hoisting* automático, movendo todas as declarações para a seção apropriada da `DATA DIVISION`.

### Tabela de Tipos

| Sintaxe Dino | Aliases Aceitos | Tipo COBOL Gerado | Descrição e Capacidade | Exemplo |
| :--- | :--- | :--- | :--- | :--- |
| `varchar(N)` | `string`, `str`, `char` | `PIC X(N)` | Cadeia de caracteres de tamanho fixo `N` bytes. | `nome varchar(30) = "Kayo"` |
| `number(N)` | `num`, `int`, `decimal` | `PIC 9(N)` | Inteiro positivo de `N` dígitos. | `idade number(3) = 20` |
| `number(I, D)` | `num`, `decimal` | `PIC 9(I)V9(D)` | Decimal fixo positivo (`I` inteiros, `D` decimais). | `salario number(6, 2) = 3500.50` |
| `snumber(N)` | `snum` | `PIC S9(N)` | Inteiro com sinal (`+` ou `-`) de `N` dígitos. | `delta snumber(4) = -15` |
| `snumber(I, D)` | `snum` | `PIC S9(I)V9(D)` | Decimal fixo com sinal (`+` ou `-`). | `saldo snumber(5, 2) = -120.50` |

### Escopos de Memória

| Prefixo | Seção COBOL | Comportamento | Exemplo |
| :--- | :--- | :--- | :--- |
| *(nenhum)* | `WORKING-STORAGE SECTION` | Memória estática persistente durante o ciclo do módulo. | `total number(6, 2) = 0` |
| `local` | `LOCAL-STORAGE SECTION` | Memória alocada e reinicializada a cada invocação da função. | `local taxa number(1, 2) = 0.15` |
| `link` | `LINKAGE SECTION` | Gerenciada automaticamente pelos parâmetros da função (ignora `= valor`). | *(gerado via assinatura)* |

> Também é possível especificar níveis hierárquicos COBOL explícitos (como `01`, `05`, `77`) antes do nome da variável quando necessário.

---

## 🔌 Entrada e Saída (I/O) e Template Strings

### Saída Formatada (`DISPLAY` + `${var}`)
Qualquer variável interpolada com `${var}` dentro de um `DISPLAY` (com aspas duplas `"..."`, simples `'...'` ou crase `` `...` ``) é expandida pelo transpilador. Variáveis de texto (`varchar`/`string`) recebem automaticamente `FUNCTION TRIM(VAR TRAILING)` para eliminar espaços em branco à direita:

```cobol
nome varchar(20) = "Kayo"
idade number(3) = 20

display "Dev: ${nome} | Idade: ${idade} anos"
/* Gera: DISPLAY "Dev: " FUNCTION TRIM(NOME TRAILING) " | Idade: " IDADE " anos". */
```

### Entrada de Dados (`input`)
O Dino oferece quatro formas ergonômicas de ler dados do terminal (`ACCEPT`), incluindo declaração + leitura em uma única linha:

```cobol
/* 1. Declaração integrada com prompt (hoisting automático sem VALUE + DISPLAY + ACCEPT) */
nome varchar(20) = input("Informe seu nome: ")

/* 2. Atribuição em variável já existente com ou sem prompt */
nome = input("Digite novamente: ")
nome = input()

/* 3. Sintaxe imperativa direta */
input "Informe sua idade: " idade
input cidade
```

---

## ➕ Atribuições e Operadores Matemáticos

O transpilador distingue automaticamente entre atribuição simples (`MOVE`) e expressões aritméticas (`COMPUTE`):

```cobol
nome = "Dino"                   /* MOVE "Dino" TO NOME. */
idade = 25                      /* MOVE 25 TO IDADE. */
total = (preco * qtd) + frete   /* COMPUTE TOTAL = (PRECO * QTD) + FRETE. */

/* Operadores compostos */
contador++                      /* ADD 1 TO CONTADOR. */
contador--                      /* SUBTRACT 1 FROM CONTADOR. */
total += 50.00                  /* ADD 50.00 TO TOTAL. */
saldo -= 15.50                  /* SUBTRACT 15.50 FROM SALDO. */
```

---

## 🔀 Estruturas de Controle (Condicionais e Laços)

### Condicional `if / else if / else / end`
Aceita tanto operadores relacionais/lógicos modernos (`==`, `!=`, `&&`, `||`) quanto operadores SQL/COBOL (`=`, `<>`, `AND`, `OR`). Operadores dentro de strings literais não são alterados.

```cobol
if idade >= 18 && ativo == "S" then
    display "Acesso total liberado"
else if idade >= 16 || autorizacao != "N" then
    display "Acesso supervisionado"
else
    display "Acesso negado"
end
```

### Seleção Múltipla `case / when / else / end`
Transpila para `EVALUATE TRUE`:

```cobol
case
    when salario >= 8000.00 then
        display "Nivel: Senior"
    when salario >= 4000.00 then
        display "Nivel: Pleno"
    else
        display "Nivel: Junior"
end
```

### Laços de Repetição (`for`, `while`, `repeat`)
Todos os laços suportam `break` (`EXIT PERFORM`), `continue` (`EXIT PERFORM CYCLE`) e aninhamento arbitrário:

```cobol
/* 1. Loop FOR estilo C/JS (suporta ++, --, += N, -= N) */
for (i = 1; i <= 5; i++)
    if i == 3 then
        continue
    end
    display "Iteracao FOR: ${i}"
end

/* 2. Loop WHILE direto */
while contador <= 3 do
    display "Iteracao WHILE: ${contador}"
    contador++
end

/* 3. Loop REPEAT de contagem fixa */
repeat 2 times
    display "Executando tarefa fixa..."
end
```

---

## 📦 Funções Externas, Contratos e Imutabilidade (`out`)

Cada arquivo `.cbl` em `src/` (ou qualquer subpasta) define uma função pública que pode ser importada e chamada por outros arquivos.

### 1. Importação (`import`)
Declare os imports no topo do arquivo antes da assinatura da função:
```cobol
import "src/financeiro/CalcularBonus.cbl"
```

### 2. Assinatura, Passagem de Parâmetros e `out`
* **Parâmetros Somente Leitura (Padrão):** Declarados como `nome tipo(tam)`. São passados `BY CONTENT` e protegidos contra alteração dentro do módulo. Qualquer tentativa de modificar um parâmetro sem `out` gera erro de imutabilidade em tempo de compilação.
* **Parâmetros de Saída / Mutáveis (`out`):** Declarados com o modificador `out nome tipo(tam)`. São passados `BY REFERENCE`, permitindo que o módulo altere o valor e o devolva ao chamador. Na chamada, exigem obrigatoriamente uma variável mutável (literais são bloqueados).
* **Verificação Estática de Contrato:** Ao chamar `CalcularBonus(sal, res)`, o transpilador valida:
  1. Se o módulo foi importado;
  2. Se a quantidade de argumentos bate com a assinatura;
  3. Se o **tipo** (`string`, `number`, `snumber`), o **tamanho** (`size`) e as **casas decimais** (`dec`) de cada variável passada são idênticos aos esperados pelo módulo.

#### Exemplo de Módulo (`src/financeiro/CalcularBonus.cbl`):
```cobol
CalcularBonus(salario number(6, 2), percentual number(2, 2), out resultado number(6, 2)).
    local fator number(3, 4) = 0
    fator = salario * percentual
    resultado = salario + fator
.
```

---

## 🔁 Parágrafos Internos e Fluxo Local (`run`)

Para organizar etapas internas dentro de um mesmo arquivo sem precisar criar vários arquivos externos, utilize parágrafos internos:

* **Declaração:** Nome iniciado obrigatoriamente com **letra minúscula**, seguido de `.`, e fechado por um `.` isolado.
* **Execução:** Chamado exclusivamente via `run nomeparagrafo` (que transpila para `PERFORM NOMEPARAGRAFO.`).
* **Escopo Compartilhado no Arquivo:** Parágrafos internos operam sobre as variáveis declaradas na função do mesmo arquivo.

```cobol
Form().
    display "==== Formulario ===="
    nome varchar(20) = input("Informe seu nome: ")
    run exibir_rodape
.

exibir_rodape.
    display "Cadastro concluido para: ${nome}"
    display "===================="
.
```

---

## 💻 Exemplos Completos de Projetos

### Projeto Modular Multi-arquivo

#### 1. `src/formularios/Form.cbl`
```cobol
Form(out nome_out varchar(20), out idade_out number(3)).
    display "==== Cadastro ===="
    nome_out = input("Informe seu nome: ")
    idade_out = input("Informe sua idade: ")
    run confirmar
.

confirmar.
    display "Dados registrados com sucesso!"
.
```

#### 2. `src/Print.cbl`
```cobol
import "src/formularios/Form.cbl"

Print().
    usuario varchar(20)
    idade number(3)

    Form(usuario, idade)
    run avaliar_maioridade
.

avaliar_maioridade.
    if idade >= 18 then
        display "Usuario ${usuario} (${idade} anos): Maior de idade."
    else
        display "Usuario ${usuario} (${idade} anos): Menor de idade."
    end
.
```

#### 3. `Main.cbl`
```cobol
import "src/Print.cbl"

Main().
    display "Iniciando sistema Dino COBOL..."
    Print() /* Chama o modulo externo Print */
    run encerrar /* Chama o paragrafo interno encerrar */
.

encerrar.
    display "Execucao finalizada."
.
```

#### Compilando e Executando:
```bash
dino build
dino run
```

---

## 🛡️ Guarda-Corpos e Diagnósticos de Erro

O transpilador valida regras estruturais e semânticas antes de invocar o GnuCOBOL, interrompendo o build com mensagens diretas caso detecte inconsistências:

| Categoria | Validação Realizada |
| :--- | :--- |
| **Estrutura de Arquivos** | Exige `Main.cbl` na raiz; bloqueia módulos com nomes duplicados em subpastas diferentes; exige inicial maiúscula em arquivos de módulo. |
| **Assinaturas e Blocos** | Bloqueia mais de uma função pública no mesmo arquivo; exige que o nome da função coincida *case-sensitive* com o arquivo; exige fechamento `.` isolado em funções e parágrafos. |
| **Parágrafos Locais** | Exige inicial minúscula em parágrafos; bloqueia chamadas com `()` em parágrafos (exigindo `run`); verifica se o parágrafo chamado via `run` foi declarado no arquivo. |
| **Segurança de Imports** | Bloqueia *path traversal* (`../` escapando da raiz do projeto); exige `import` explícito antes de chamar qualquer função externa. |
| **Contratos e Tipos** | Valida número de argumentos, tipo (`string`, `number`, `snumber`), tamanho (`size`) e decimais (`dec`) entre chamador e módulo importado. |
| **Imutabilidade** | Impede atribuições (`=`, `MOVE`, `COMPUTE`, `ADD`, `SUBTRACT`, `ACCEPT`) sobre parâmetros não marcados com `out`, e bloqueia literais em argumentos `out`. |