-- Teste transacional: classificação real da avaliação de 40 questões.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES('f5000000-0000-4000-8000-000000000001','prova-4bim-1b-2026',
'Prova bimestral fictícia',false,90,3,'exam');
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active)
SELECT gen_random_uuid(),'f5000000-0000-4000-8000-000000000001',n,
'objective','Questão CI '||n,
'[{"key":"A","text":"Correta"},{"key":"B","text":"Incorreta"},{"key":"C","text":"Outra"},{"key":"D","text":"Outra"}]'::jsonb,
'A',1,true
FROM generate_series(1,40) n;
\i migrations/032_prova_bimestral_28_10_2.sql
DO $verify$
DECLARE easies int; mediums int; hards int; total numeric;
BEGIN
 SELECT count(*) FILTER(WHERE difficulty='facil'),
   count(*) FILTER(WHERE difficulty='media'),
   count(*) FILTER(WHERE difficulty='dificil'),
   sum(points) INTO easies,mediums,hards,total
 FROM public.questions WHERE exam_id='f5000000-0000-4000-8000-000000000001';
 IF easies<>28 OR mediums<>10 OR hards<>2 OR total<>10 THEN
  RAISE EXCEPTION 'Distribuição incorreta: %, %, %, %',easies,mediums,hards,total;END IF;
 IF EXISTS(SELECT 1 FROM public.questions q WHERE q.exam_id='f5000000-0000-4000-8000-000000000001' AND q.points<>0.25)
 THEN RAISE EXCEPTION 'Alguma questão não vale 0,25';END IF;
END;$verify$;
ROLLBACK;
