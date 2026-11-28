*> ============================================================================
*> SISTEMA DE FOLHA E AUDITORIA FINANCEIRA - TESTE COMPLETO DO FRAMEWORK DINO
*> ============================================================================

INICIO-PROCESSAMENTO.
    empresa varchar(45) = "DinoTech Engenharia de Sistemas Ltda"
    unidade varchar(35) = "Guarapari - Espirito Santo"
    header_gigante varchar(150) = "Motor financeiro nativo compilado via Dino COBOL -> GnuCOBOL -> C -> Binario ELF com precisao decimal fixa e zero overhead de runtime!"

    total_funcionarios number(2) = 4
    idx number(2) = 1

    func_nome varchar(30)
    func_cargo varchar(25)
    func_anos number(2)
    func_bruto number(7, 2)
    func_banco_horas snumber(4, 2)

    val_bonus number(7, 2) = 0
    val_imposto number(7, 2) = 0
    val_liquido number(7, 2) = 0

    folha_bruta_total number(9, 2) = 0
    folha_liquida_total number(9, 2) = 0
    imposto_total number(9, 2) = 0
    orcamento_max number(9, 2) = 25000.00
    margem_restante snumber(9, 2) = 0

    DISPLAY "======================================================================"
    DISPLAY "${empresa} | Unidade: ${unidade}"
    DISPLAY "${header_gigante}"
    DISPLAY "======================================================================"

    PERFORM PROCESSAR-EQUIPE VARYING idx FROM 1 BY 1 UNTIL idx > total_funcionarios

    COMPUTE margem_restante = orcamento_max - folha_liquida_total

    DISPLAY "----------------------------------------------------------------------"
    DISPLAY "FECHAMENTO EXECUTIVO DA FOLHA (${total_funcionarios} colaboradores processados):"
    DISPLAY "Total Bruto + Bonus : R$ ${folha_bruta_total}"
    DISPLAY "Total IRRF Retido   : R$ ${imposto_total}"
    DISPLAY "Total Liquido Pago  : R$ ${folha_liquida_total}"
    DISPLAY "Saldo Orcamentario  : R$ ${margem_restante}"

    IF margem_restante >= 0
        DISPLAY "STATUS AUDITORIA    : DENTRO DO ORCAMENTO PREVISTO"
    ELSE
        DISPLAY "STATUS AUDITORIA    : ALERTA DE ESTOURO ORCAMENTARIO!"
    END-IF
    DISPLAY "======================================================================"
    STOP RUN.

PROCESSAR-EQUIPE.
    EVALUATE idx
        WHEN 1
            MOVE "Kayo Silva" TO func_nome
            MOVE "Arquiteto COBOL/C" TO func_cargo
            MOVE 6 TO func_anos
            MOVE 8500.00 TO func_bruto
            MOVE 14.50 TO func_banco_horas
        WHEN 2
            MOVE "Mariana Costa" TO func_nome
            MOVE "Engenheira de Dados" TO func_cargo
            MOVE 3 TO func_anos
            MOVE 6200.00 TO func_bruto
            MOVE -4.25 TO func_banco_horas
        WHEN 3
            MOVE "Lucas Almeida" TO func_nome
            MOVE "Dev Backend Junior" TO func_cargo
            MOVE 1 TO func_anos
            MOVE 2100.00 TO func_bruto
            MOVE 2.00 TO func_banco_horas
        WHEN 4
            MOVE "Fernanda Rocha" TO func_nome
            MOVE "Tech Lead Mainframe" TO func_cargo
            MOVE 8 TO func_anos
            MOVE 11200.00 TO func_bruto
            MOVE -12.75 TO func_banco_horas
    END-EVALUATE

    *> Chama os 2 modulos de calculo em src/
    CALL "calc_bonus" USING func_bruto func_anos val_bonus
    COMPUTE func_bruto = func_bruto + val_bonus

    CALL "calc_irrf" USING func_bruto val_imposto
    COMPUTE val_liquido = func_bruto - val_imposto

    *> Acumula totalizadores
    ADD func_bruto TO folha_bruta_total
    ADD val_imposto TO imposto_total
    ADD val_liquido TO folha_liquida_total

    *> Chama o modulo de relatorio em src/
    CALL "relatorio_linha" USING idx func_nome func_cargo val_liquido func_banco_horas.
