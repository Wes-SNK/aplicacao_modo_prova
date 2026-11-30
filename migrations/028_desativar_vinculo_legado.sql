-- 028: a vinculação de avaliação por turma passa exclusivamente pelo fluxo canônico.
-- O endpoint antigo permite configurações divergentes e deixa de ser exposto ao professor.
-- As funções de monitoramento e liberação individual continuam disponíveis.
REVOKE ALL ON FUNCTION public.teacher_supervision_configure_v3(text,text,boolean)
 FROM PUBLIC,anon,authenticated;
