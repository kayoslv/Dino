*> Modulo de calculo de bonus com parametros via LINKAGE e variavel LOCAL
USING p_salario p_resultado.
    link p_salario number(6, 2)
    link p_resultado number(6, 2)
    local taxa number(1, 2) = 0.20

    COMPUTE p_resultado = p_salario * taxa
    GOBACK.
