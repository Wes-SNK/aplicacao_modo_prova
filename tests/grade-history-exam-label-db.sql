-- Verifica que o histórico identifica o exame de origem sem editar notas arquivadas.
-- Dados exclusivamente fictícios, revertidos integralmente por ROLLBACK.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES
 ('f8000000-0000-4000-8000-000000000001','ci-historico-prova','Prova (título atualizado)',false,60,3,'exam'),
 ('f8000000-0000-4000-8000-000000000002','ci-historico-simulado','Simulado de Revisão',false,60,3,'simulation');
INSERT INTO public.students(id,name,class_group,active)
VALUES ('f8000000-0000-4000-8000-000000000003','ALUNO CI HISTORICO','CI HISTORICO',true);
INSERT INTO public.grade_history(
 attempt_id,exam_id,student_id,exam_slug,exam_title,student_name,
 class_group,status,score,max_score,submitted_at,submission_reason)
VALUES
 ('f8000000-0000-4000-8000-000000000004',
  'f8000000-0000-4000-8000-000000000001',
  'f8000000-0000-4000-8000-000000000003',
  'ci-historico-prova','Prova (título original)','ALUNO CI HISTORICO',
  'CI HISTORICO','submitted',7.50,10,now(),'submitted'),
 ('f8000000-0000-4000-8000-000000000005',
  'f8000000-0000-4000-8000-000000000002',
  'f8000000-0000-4000-8000-000000000003',
  'ci-historico-simulado','Simulado de Revisão','ALUNO CI HISTORICO',
  'CI HISTORICO','submitted',8.50,10,now(),'submitted');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE d jsonb; r jsonb;
BEGIN
 d:=public.teacher_dashboard('ci-historico-prova');
 IF jsonb_array_length(d->'grade_history')<>1 THEN
   RAISE EXCEPTION 'Histórico exibiu provas de outras avaliações';
 END IF;
 r:=d->'grade_history'->0;
 IF r->>'exam_title' IS DISTINCT FROM 'Prova (título original)' OR
    r->>'exam_slug' IS DISTINCT FROM 'ci-historico-prova' THEN
   RAISE EXCEPTION 'Título original ou slug da avaliação não foi retornado';
 END IF;
 IF (r->>'score')::numeric<>7.50 OR (r->>'max_score')::numeric<>10 THEN
   RAISE EXCEPTION 'Nota ou nota máxima divergente';
 END IF;
 d:=public.teacher_dashboard('ci-historico-simulado');
 IF jsonb_array_length(d->'grade_history')<>1 OR
   d->'grade_history'->0->>'exam_title' IS DISTINCT FROM 'Simulado de Revisão' OR
   d->'grade_history'->0->>'exam_slug' IS DISTINCT FROM 'ci-historico-simulado' THEN
   RAISE EXCEPTION 'Não foi possível identificar a avaliação do segundo registro';
 END IF;
END;$test$;
SET LOCAL ROLE postgres;
ROLLBACK;
