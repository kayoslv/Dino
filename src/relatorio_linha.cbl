*> Modulo de impressao de holerite resumido
USING p_id p_nome p_cargo p_liquido p_saldo_banco_horas.
    link p_id number(3)
    link p_nome varchar(30)
    link p_cargo varchar(25)
    link p_liquido number(7, 2)
    link p_saldo_banco_horas snumber(4, 2)
    local tag varchar(12) = "[AUDIT-OK]"

    DISPLAY "${tag} #${p_id} | Colaborador: ${p_nome} (${p_cargo}) | Liquido: R$ ${p_liquido} | Banco Horas: ${p_saldo_banco_horas}h"
    GOBACK.
