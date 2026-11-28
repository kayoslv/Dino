*> Modulo de bonificacao corporativa
USING p_salario p_anos p_bonus.
    link p_salario number(7, 2)
    link p_anos number(2)
    link p_bonus number(7, 2)
    local perc_tempo number(1, 2) = 0.00
    local extra_fixo number(5, 2) = 250.00

    IF p_anos >= 5
        MOVE 0.18 TO perc_tempo
    ELSE
        IF p_anos >= 2
            MOVE 0.10 TO perc_tempo
        ELSE
            MOVE 0.05 TO perc_tempo
        END-IF
    END-IF

    COMPUTE p_bonus = (p_salario * perc_tempo) + extra_fixo
    GOBACK.
