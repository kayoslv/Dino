*> Modulo de calculo de IRRF por faixa salarial
USING p_bruto p_imposto.
    link p_bruto number(7, 2)
    link p_imposto number(7, 2)
    local aliquota number(1, 3) = 0.000
    local deducao number(5, 2) = 0.00

    EVALUATE TRUE
        WHEN p_bruto <= 2259.20
            MOVE 0 TO p_imposto
        WHEN p_bruto <= 3751.05
            MOVE 0.150 TO aliquota
            MOVE 381.44 TO deducao
            COMPUTE p_imposto = (p_bruto * aliquota) - deducao
        WHEN OTHER
            MOVE 0.275 TO aliquota
            MOVE 896.00 TO deducao
            COMPUTE p_imposto = (p_bruto * aliquota) - deducao
    END-EVALUATE

    IF p_imposto < 0
        MOVE 0 TO p_imposto
    END-IF
    GOBACK.
