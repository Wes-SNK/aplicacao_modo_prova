-- Preparação da integração 038: dados exclusivamente sintéticos no PostgreSQL CI.
INSERT INTO public.students(id,name,class_group,active) VALUES
 ('f8000000-0000-4000-8000-000000000001','CI 038 ALUNO A','CI 038',true),
 ('f8000000-0000-4000-8000-000000000002','CI 038 ALUNO B','CI 038',true);
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode) VALUES
 ('f8000000-0000-4000-8000-000000000010','ci-038-prorrogacao','CI 038 Prova',true,60,3,'exam'),
 ('f8000000-0000-4000-8000-000000000011','ci-038-controle','CI 038 Outra prova',true,60,3,'exam');
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active) VALUES
 ('f8000000-0000-4000-8000-000000000020',
 'f8000000-0000-4000-8000-000000000010',1,'objective','Questão CI 038',
 '[{"key":"A","text":"Correta"},{"key":"B","text":"Errada"},{"key":"C","text":"Outra"},{"key":"D","text":"Outra"}]'::jsonb,'A',1,true);
INSERT INTO public.attempts(id,exam_id,student_id,session_token,status,started_at,score,max_score,submitted_at,submission_reason) VALUES
 ('f8000000-0000-4000-8000-000000000030',
 'f8000000-0000-4000-8000-000000000010',
 'f8000000-0000-4000-8000-000000000001',
 'f8000000-0000-4000-8000-000000000040',
 'in_progress',now()-interval '20 minutes',NULL,NULL,NULL,NULL),
 ('f8000000-0000-4000-8000-000000000031',
 'f8000000-0000-4000-8000-000000000010',
 'f8000000-0000-4000-8000-000000000002',
 'f8000000-0000-4000-8000-000000000041',
 'submitted',now()-interval '50 minutes',8,10,now()-interval '5 minutes','submitted');
INSERT INTO public.answers(attempt_id,question_id,answer) VALUES
 ('f8000000-0000-4000-8000-000000000030',
 'f8000000-0000-4000-8000-000000000020','{"value":"A"}'::jsonb);
