Main.
       nome varchar(20)
       idade number(3)
       display "====================="
       run formulario
       run imprimirResultado
stop run.

formulario.
       nome = input("Informe seu nome: ")
       idade = input("Informe sua idade: ")
.

imprimirResultado.
       display "nome ${nome}, idade ${idade}"
.
