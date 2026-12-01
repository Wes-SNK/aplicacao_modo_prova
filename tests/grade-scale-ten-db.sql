-- Grading 0..10: testes reais em banco isolado sem persistência.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES('f7000000-0000-4000-8000-000000000001','ci-nota-dez','Prova de 40 questões',true,60,3,'exam');
INSERT INTO public.students(id,name,class_group,active) VALUES
 ('f7000000-0000-4000-8000-000000000002','ALUNO METADE','CI NOTAS',true),
 ('f7000000-0000-4000-8000-000000000003','ALUNO COMPLETO','CI NOTAS',true);
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active)
SELECT gen_random_uuid(),'f7000000-0000-4000-8000-000000000001',n,
  'objective','Questão nota CI '||n,
  '[{"key":"A","text":"Certa"},{"key":"B","text":"Errada"},{"key":"C","text":"Outra"},{"key":"D","text":"Outra"}]'::jsonb,
  'A',0.25,true
FROM generate_series(1,40) n;
INSERT INTO public.attempts(id,exam_id,student_id,status,started_at)
VALUES
 ('f7000000-0000-4000-8000-000000000004','f7000000-0000-4000-8000-000000000001',
 'f7000000-0000-4000-8000-000000000002','in_progress',now()),
 ('f7000000-0000-4000-8000-000000000005','f7000000-0000-4000-8000-000000000001',
 'f7000000-0000-4000-8000-000000000003','in_progress',now());
INSERT INTO public.answers(attempt_id,question_id,answer)
SELECT 'f7000000-0000-4000-8000-000000000004',q.id,'{"value":"A"}'::jsonb
FROM public.questions q WHERE q.exam_id='f7000000-0000-4000-8000-000000000001'
AND q.position<=20;
INSERT INTO public.answers(attempt_id,question_id,answer)
SELECT 'f7000000-0000-4000-8000-000000000005',q.id,'{"value":"A"}'::jsonb
FROM public.questions q WHERE q.exam_id='f7000000-0000-4000-8000-000000000001';
DO $verify$
DECLARE s numeric;m numeric;
BEGIN
 SELECT score,max_score INTO s,m FROM public._grade_attempt('f7000000-0000-4000-8000-000000000004');
 IF s<>5 OR m<>10 THEN RAISE EXCEPTION '20/40 corretas devem resultar em 5/10, retornou %/%',s,m;END IF;
 SELECT score,max_score INTO s,m FROM public._grade_attempt('f7000000-0000-4000-8000-000000000005');
 IF s<>10 OR m<>10 THEN RAISE EXCEPTION '40/40 corretas devem resultar em 10/10, retornou %/%',s,m;END IF;
END;$verify$;
-- Notas concluídas são imutáveis mesmo após converter o cálculo para 0..10.
UPDATE public.attempts SET status='submitted',submitted_at=now(),submission_reason='submitted'
WHERE id IN ('f7000000-0000-4000-8000-000000000004','f7000000-0000-4000-8000-000000000005');
DO $verify$
DECLARE forbidden boolean:=false;
BEGIN
 BEGIN
   PERFORM public._grade_attempt('f7000000-0000-4000-8000-000000000004');
 EXCEPTION WHEN OTHERS THEN forbidden:=true;END;
 IF NOT forbidden THEN RAISE EXCEPTION 'Recalculou nota finalizada';END IF;
 IF (SELECT count(*) FROM public.grade_history
    WHERE exam_id='f7000000-0000-4000-8000-000000000001'
    AND max_score=10 AND score IN(5,10))<>2
 THEN RAISE EXCEPTION 'Notas não arquivadas corretamente';END IF;
END;$verify$;
ROLLBACK;
