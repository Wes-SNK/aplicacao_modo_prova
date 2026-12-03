-- 037: dados fictícios no PostgreSQL isolado ANTES de aplicar a migração.
-- A migração de produção procura o slug da prova e as posições 2, 5 e 22.
INSERT INTO public.students(id,name,class_group,active) VALUES
('f7000000-0000-4000-8000-000000000001','CI ALUNO ANULACAO','CI 037',true),
('f7000000-0000-4000-8000-000000000002','CI ALUNO CONTROLE','CI 037',true);
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode) VALUES
('f7000000-0000-4000-8000-000000000010','prova-4bim-1b-2026','CI Prova 037',true,120,3,'exam'),
('f7000000-0000-4000-8000-000000000011','ci-037-controle','CI Outra prova',true,120,3,'exam');
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active)
SELECT ('f7000000-0000-4000-8000-'||lpad(gs::text,12,'0'))::uuid,
 'f7000000-0000-4000-8000-000000000010',gs,'objective','Questão de teste '||gs,
 '[{"key":"A","text":"Correta"},{"key":"B","text":"Errada"},{"key":"C","text":"Outra"},{"key":"D","text":"Outra"}]'::jsonb,
 'A',0.25,true FROM generate_series(1,40) AS gs;
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active) VALUES
('f7000000-0000-4000-8000-000000000101','f7000000-0000-4000-8000-000000000011',
 1,'objective','Controle',
 '[{"key":"A","text":"Correta"},{"key":"B","text":"Errada"},{"key":"C","text":"Outra"},{"key":"D","text":"Outra"}]'::jsonb,
 'A',1,true);
INSERT INTO public.attempts(id,exam_id,student_id,status,started_at) VALUES
('f7000000-0000-4000-8000-000000000201','f7000000-0000-4000-8000-000000000010',
 'f7000000-0000-4000-8000-000000000001','in_progress',now()),
('f7000000-0000-4000-8000-000000000202','f7000000-0000-4000-8000-000000000010',
 'f7000000-0000-4000-8000-000000000002','in_progress',now()),
('f7000000-0000-4000-8000-000000000203','f7000000-0000-4000-8000-000000000011',
 'f7000000-0000-4000-8000-000000000001','in_progress',now());
INSERT INTO public.answers(attempt_id,question_id,answer)
SELECT 'f7000000-0000-4000-8000-000000000201',
 ('f7000000-0000-4000-8000-'||lpad(pos::text,12,'0'))::uuid,
 jsonb_build_object('value', CASE WHEN pos IN (2,5,22) THEN 'B' ELSE 'A' END)
FROM generate_series(1,12) AS pos;
