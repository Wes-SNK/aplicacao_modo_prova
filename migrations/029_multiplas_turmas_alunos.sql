-- 029: Múltiplo vínculo de turma excepcional, sem duplicar alunos ou notas.
-- Mantém students.class_group como turma principal. Todas as operações de professor são autenticadas.
CREATE TABLE public.student_class_memberships (
 student_id uuid NOT NULL REFERENCES public.students(id) ON DELETE CASCADE,
 class_group text NOT NULL CHECK (length(btrim(class_group)) BETWEEN 1 AND 80),
 created_at timestamptz NOT NULL DEFAULT now(),
 created_by uuid,
 PRIMARY KEY(student_id,class_group)
);
CREATE INDEX student_class_memberships_class_idx ON public.student_class_memberships(class_group);
ALTER TABLE public.student_class_memberships ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.student_class_memberships FROM PUBLIC,anon,authenticated;

-- Apenas funções autenticadas de professor alteram vínculos. O aluno acessa turmas pela regra de membro.
CREATE FUNCTION public._student_in_class(p_student_id uuid,p_class_group text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='public' AS $fn$
 SELECT EXISTS(
   SELECT 1 FROM public.students s WHERE s.id=p_student_id AND s.class_group=p_class_group
 ) OR EXISTS(
   SELECT 1 FROM public.student_class_memberships m
   WHERE m.student_id=p_student_id AND m.class_group=p_class_group
 );
$fn$;
REVOKE ALL ON FUNCTION public._student_in_class(uuid,text) FROM PUBLIC,anon,authenticated;

-- Fonte única para selects: não permitir digitação de turmas inexistentes.
CREATE FUNCTION public.teacher_class_options()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 SELECT coalesce(jsonb_agg(g ORDER BY g),'[]'::jsonb) INTO result FROM (
   SELECT DISTINCT class_group g FROM public.students WHERE class_group IS NOT NULL
   UNION SELECT class_group g FROM public.class_current_exam
   UNION SELECT class_group g FROM public.student_class_memberships
 ) options WHERE btrim(g)<>'';
 RETURN result;
END;$fn$;
REVOKE ALL ON FUNCTION public.teacher_class_options() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_class_options() TO authenticated;

CREATE FUNCTION public.teacher_student_save_with_classes(
 p_student_id uuid,p_name text,p_class_group text,
 p_extra_classes text[] DEFAULT '{}'::text[],p_confirm_additional boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE v_id uuid;v_group text;v_extras text[];v_previous text[];v_existing_group text;
        v_result jsonb;v_candidate text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 v_group:=btrim(coalesce(p_class_group,''));
 IF length(btrim(coalesce(p_name,''))) NOT BETWEEN 3 AND 120 OR
   length(v_group) NOT BETWEEN 1 AND 80
 THEN RAISE EXCEPTION 'Nome ou turma inválidos';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.students WHERE class_group=v_group
   UNION SELECT 1 FROM public.class_current_exam WHERE class_group=v_group)
 THEN RAISE EXCEPTION 'Selecione uma turma existente';END IF;
 IF coalesce(array_length(p_extra_classes,1),0)>20
 THEN RAISE EXCEPTION 'Número de vínculos adicionais excedido';END IF;
 IF EXISTS(SELECT 1 FROM unnest(coalesce(p_extra_classes,'{}'::text[])) x
     WHERE length(btrim(coalesce(x,''))) NOT BETWEEN 1 AND 80)
 THEN RAISE EXCEPTION 'Turma adicional inválida';END IF;
 SELECT coalesce(array_agg(DISTINCT btrim(x) ORDER BY btrim(x)),'{}'::text[])
 INTO v_extras FROM unnest(coalesce(p_extra_classes,'{}'::text[])) x
 WHERE btrim(x)<>v_group;
 FOREACH v_candidate IN ARRAY v_extras LOOP
   IF NOT EXISTS(SELECT 1 FROM public.students WHERE class_group=v_candidate
      UNION SELECT 1 FROM public.class_current_exam WHERE class_group=v_candidate)
   THEN RAISE EXCEPTION 'Turma adicional não cadastrada: %',v_candidate;END IF;
 END LOOP;
 IF p_student_id IS NOT NULL THEN
   SELECT s.class_group INTO v_existing_group FROM public.students s
   WHERE s.id=p_student_id FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Estudante não encontrado';END IF;
 END IF;
 SELECT coalesce(array_agg(m.class_group ORDER BY m.class_group),'{}'::text[])
 INTO v_previous FROM public.student_class_memberships m WHERE m.student_id=p_student_id;
 IF (v_extras IS DISTINCT FROM v_previous) AND
    (cardinality(v_extras)>0 OR cardinality(v_previous)>0) AND
    NOT coalesce(p_confirm_additional,false)
 THEN RAISE EXCEPTION 'Confirme explicitamente a alteração dos vínculos adicionais';END IF;
 -- Rejeita nomes indistinguíveis dentro de qualquer turma vinculada (principal ou excepcional).
 IF EXISTS(SELECT 1 FROM public.students s
   WHERE s.active AND s.id IS DISTINCT FROM p_student_id
   AND lower(btrim(s.name))=lower(btrim(p_name))
   AND EXISTS(SELECT 1 FROM unnest(array_prepend(v_group,v_extras)) g
      WHERE public._student_in_class(s.id,g))
 ) THEN RAISE EXCEPTION 'Já existe aluno com esse nome em uma das turmas selecionadas';END IF;
 -- Não desconectar aluno com tentativa ou presença ainda ativa da avaliação da turma.
 IF p_student_id IS NOT NULL AND EXISTS(
   SELECT 1 FROM public.exam_supervision sup
   LEFT JOIN public.attempts a ON a.exam_id=sup.exam_id AND a.student_id=p_student_id
   LEFT JOIN public.exam_lobby l ON l.exam_id=sup.exam_id AND l.student_id=p_student_id
   WHERE (sup.class_group=v_existing_group OR sup.class_group=ANY(v_previous))
     AND sup.class_group<>v_group AND NOT sup.class_group=ANY(v_extras)
     AND ((a.status IN ('ready','in_progress')) OR
       (l.lobby_allowed AND l.last_seen_at>now()-interval '45 seconds'))
 ) THEN RAISE EXCEPTION 'Não é possível remover vínculo durante tentativa ou presença ativa na sala';END IF;
 v_result:=public.teacher_student_save(p_student_id,p_name,v_group);
 v_id:=(v_result->>'id')::uuid;
 DELETE FROM public.student_class_memberships WHERE student_id=v_id
   AND NOT(class_group=ANY(v_extras));
 INSERT INTO public.student_class_memberships(student_id,class_group,created_by)
 SELECT v_id,unnest(v_extras),auth.uid()
 ON CONFLICT(student_id,class_group) DO NOTHING;
 RETURN jsonb_build_object('ok',true,'id',v_id,'class_group',v_group,
  'extra_classes',to_jsonb(v_extras));
END;$fn$;
REVOKE ALL ON FUNCTION public.teacher_student_save_with_classes(uuid,text,text,text[],boolean)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_student_save_with_classes(uuid,text,text,text[],boolean)
 TO authenticated;

CREATE OR REPLACE FUNCTION public.student_lobby_join(p_exam_slug text, p_student_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_super public.exam_supervision;
 v_student public.students;v_matches integer;v_lobby public.exam_lobby;
BEGIN
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug;
 IF v_exam.id IS NULL THEN RAISE EXCEPTION 'Avaliação indisponível';END IF;
 SELECT * INTO v_super FROM public.exam_supervision WHERE exam_id=v_exam.id;
 IF NOT coalesce(v_super.enabled,false) THEN
  RETURN jsonb_build_object('supervised',false);END IF;
 -- A recepção pode abrir antes de a prova ser publicada; nenhum enunciado é
 -- disponibilizado até o professor ativar o exame e autorizar o aluno.
 SELECT count(*) INTO v_matches FROM public.students
 WHERE active AND public._student_in_class(id,v_super.class_group) AND
 lower(btrim(name))=lower(btrim(p_student_name));
 IF v_matches=0 THEN RAISE EXCEPTION 'Estudante não encontrado nesta turma';END IF;
 IF v_matches>1 THEN RAISE EXCEPTION 'Nome ambíguo. Solicite identificação ao professor';END IF;
 SELECT * INTO v_student FROM public.students
 WHERE active AND public._student_in_class(id,v_super.class_group)
 AND lower(btrim(name))=lower(btrim(p_student_name)) LIMIT 1;
 IF EXISTS(SELECT 1 FROM public.attempts
 WHERE exam_id=v_exam.id AND student_id=v_student.id
 AND status IN ('submitted','auto_submitted')) THEN
  RAISE EXCEPTION 'Avaliação já finalizada';END IF;
 INSERT INTO public.exam_lobby(exam_id,student_id,avatar_style,access_requested_at,
    requested_at,lobby_allowed)
 VALUES(v_exam.id,v_student.id,mod(abs(hashtext(v_student.id::text)),6),
    now(),now(),true)
 ON CONFLICT(exam_id,student_id) DO UPDATE
 SET access_requested_at=now(),requested_at=now(),
     lobby_allowed=true,last_seen_at=now()
 RETURNING * INTO v_lobby;
 RETURN jsonb_build_object('supervised',true,'lobby_token',v_lobby.lobby_token,
  'student_name',v_student.name,'exam_title',v_exam.title,
  'authorized',v_lobby.authorized,'lobby_allowed',v_lobby.lobby_allowed);
END;$function$;

CREATE OR REPLACE FUNCTION public.student_lobby_enter(p_lobby_token uuid, p_user_agent text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE l public.exam_lobby;e public.exams;s public.students;a public.attempts;
 q jsonb;ans jsonb;
BEGIN
 SELECT * INTO l FROM public.exam_lobby
 WHERE lobby_token=p_lobby_token FOR UPDATE;
 IF l.exam_id IS NULL THEN RAISE EXCEPTION 'Sala de espera inválida';END IF;
 SELECT * INTO e FROM public.exams WHERE id=l.exam_id;
 IF NOT public._exam_available(e) THEN
  RAISE EXCEPTION 'Avaliação indisponível';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.exam_supervision g
 WHERE g.exam_id=e.id AND g.enabled) THEN
  RAISE EXCEPTION 'Sala de espera não está ativa';END IF;
 IF NOT l.lobby_allowed THEN RAISE EXCEPTION 'Aguarde autorização de entrada na sala';END IF;
 IF NOT l.authorized THEN RAISE EXCEPTION 'Aguarde autorização de início da prova';END IF;
 SELECT * INTO s FROM public.students WHERE id=l.student_id AND active;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.exam_supervision g
 WHERE g.exam_id=e.id AND public._student_in_class(s.id,g.class_group)) THEN
  RAISE EXCEPTION 'Estudante fora da turma autorizada';END IF;
 SELECT * INTO a FROM public.attempts WHERE exam_id=e.id AND student_id=s.id FOR UPDATE;
 IF a.id IS NULL THEN
   INSERT INTO public.attempts(exam_id,student_id,user_agent)
   VALUES(e.id,s.id,p_user_agent) RETURNING * INTO a;
 ELSIF a.status IN ('submitted','auto_submitted') THEN
   RAISE EXCEPTION 'Avaliação já finalizada';
 ELSIF a.status='in_progress' THEN
   IF NOT a.resume_allowed THEN
     RAISE EXCEPTION 'Avaliação já iniciada. Peça ao professor a liberação de retomada';
   END IF;
   UPDATE public.attempts SET session_token=gen_random_uuid(),
    resume_allowed=false,last_seen_at=now(),
    user_agent=coalesce(p_user_agent,user_agent)
   WHERE id=a.id RETURNING * INTO a;
 ELSE
   UPDATE public.attempts SET last_seen_at=now(),
    user_agent=coalesce(p_user_agent,user_agent)
   WHERE id=a.id RETURNING * INTO a;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'type',x.type,
  'stem',x.stem,'options',x.options) ORDER BY x.sort_key),'[]'::jsonb) INTO q
 FROM (SELECT q.*,md5(a.session_token::text||q.id::text) AS sort_key
  FROM public.questions q WHERE q.exam_id=e.id AND q.active
  AND q.type='objective') x;
 SELECT coalesce(jsonb_object_agg(question_id::text,answer),'{}'::jsonb)
 INTO ans FROM public.answers WHERE attempt_id=a.id;
 RETURN jsonb_build_object(
 'attempt_id',a.id,'session_token',a.session_token,'status',a.status,
 'student_name',s.name,'exam_title',e.title,'assessment_mode',e.assessment_mode,
 'duration_minutes',e.duration_minutes,'max_occurrences',e.max_occurrences,
 'occurrences',a.occurrences,'started_at',a.started_at,
 'ends_at',CASE WHEN a.started_at IS NULL THEN NULL
   ELSE a.started_at+make_interval(mins=>e.duration_minutes) END,
 'questions',q,'answers',ans,'review_flags',coalesce(a.review_flags,'{}'::jsonb),
 'supervised',true);
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_supervision_roster_by_class(p_exam_slug text, p_class_group text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_super public.exam_supervision;v_students jsonb;v_groups jsonb;v_target text;v_matches_config boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug;
 IF v_exam.id IS NULL THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT * INTO v_super FROM public.exam_supervision WHERE exam_id=v_exam.id;
 v_target:=coalesce(nullif(btrim(p_class_group),''),v_super.class_group);
 v_matches_config:=v_target IS NOT DISTINCT FROM v_super.class_group AND v_super.exam_id IS NOT NULL;
 IF v_target IS NOT NULL AND NOT EXISTS(
   SELECT 1 FROM public.students WHERE active AND public._student_in_class(id,v_target)
 ) THEN RAISE EXCEPTION 'Turma sem estudantes ativos ou não encontrada';END IF;
 SELECT coalesce(jsonb_agg(c.class_group),'[]'::jsonb) INTO v_groups FROM (
  SELECT DISTINCT s.class_group FROM public.students s WHERE s.active AND s.class_group IS NOT NULL
  UNION SELECT DISTINCT m.class_group FROM public.student_class_memberships m
  JOIN public.students s ON s.id=m.student_id WHERE s.active
 ) c;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',s.id,'name',s.name,'class_group',v_target,
  'waiting',coalesce(l.lobby_allowed,false) AND l.requested_at IS NOT NULL,
  'lobby_allowed',coalesce(l.lobby_allowed,false),
  'lobby_requested',l.access_requested_at IS NOT NULL,'authorized',coalesce(l.authorized,false),
  'last_seen',l.last_seen_at,'requested_at',l.requested_at,
  'help_pending',l.help_requested_at IS NOT NULL AND
      (l.help_resolved_at IS NULL OR l.help_resolved_at<l.help_requested_at),
  'avatar_x',l.avatar_x,'avatar_y',l.avatar_y,'avatar_style',l.avatar_style,
  'status',coalesce(a.status,'not_started'),
  'started_at',a.started_at,'occurrences',coalesce(a.occurrences,0),
  'answered',coalesce(ans.qty,0),'total',qcount.total,
  'current_position',l.current_position,
  'remaining_seconds',CASE WHEN a.started_at IS NOT NULL AND
    v_exam.duration_minutes IS NOT NULL AND a.status='in_progress' THEN
    greatest(0,extract(epoch from (a.started_at+
      make_interval(mins=>v_exam.duration_minutes)-now()))::integer)
    ELSE NULL END
 ) ORDER BY s.name),'[]'::jsonb) INTO v_students
 FROM public.students s
 LEFT JOIN public.exam_lobby l ON l.student_id=s.id AND l.exam_id=v_exam.id
 LEFT JOIN public.attempts a ON a.student_id=s.id AND a.exam_id=v_exam.id
 LEFT JOIN LATERAL (
  SELECT count(*)::int qty FROM public.answers ans
  WHERE ans.attempt_id=a.id AND ans.answer IS NOT NULL
    AND nullif(ans.answer->>'value','') IS NOT NULL
 ) ans ON true
 CROSS JOIN LATERAL (
   SELECT count(*)::int total FROM public.questions q
    WHERE q.exam_id=v_exam.id AND q.active AND q.type='objective'
 ) qcount
 WHERE s.active AND v_target IS NOT NULL
  AND public._student_in_class(s.id,v_target);
 RETURN jsonb_build_object('enabled',coalesce(v_super.enabled,false) AND v_matches_config,
  'class_group',v_target,'configured_class_group',v_super.class_group,
  'preview_only',NOT v_matches_config,
  'configured_enabled',coalesce(v_super.enabled,false),
  'require_code',false,
  'classes',v_groups,
  'is_active',v_exam.is_active,'students',v_students,
  'server_time',now());
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_supervision_roster(p_exam_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_super public.exam_supervision;v_students jsonb;v_groups jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug;
 IF v_exam.id IS NULL THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT * INTO v_super FROM public.exam_supervision WHERE exam_id=v_exam.id;
 SELECT coalesce(jsonb_agg(c.class_group),'[]'::jsonb) INTO v_groups FROM (
  SELECT DISTINCT s.class_group FROM public.students s WHERE s.active AND s.class_group IS NOT NULL
  UNION SELECT DISTINCT m.class_group FROM public.student_class_memberships m
  JOIN public.students s ON s.id=m.student_id WHERE s.active
 ) c;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',s.id,'name',s.name,'class_group',v_super.class_group,
  'waiting',coalesce(l.lobby_allowed,false) AND l.requested_at IS NOT NULL,
  'lobby_allowed',coalesce(l.lobby_allowed,false),
  'lobby_requested',l.access_requested_at IS NOT NULL,'authorized',coalesce(l.authorized,false),
  'last_seen',l.last_seen_at,'requested_at',l.requested_at,
  'help_pending',l.help_requested_at IS NOT NULL AND
      (l.help_resolved_at IS NULL OR l.help_resolved_at<l.help_requested_at),
  'avatar_x',l.avatar_x,'avatar_y',l.avatar_y,'avatar_style',l.avatar_style,
  'status',coalesce(a.status,'not_started'),
  'started_at',a.started_at,'occurrences',coalesce(a.occurrences,0),
  'answered',coalesce(ans.qty,0),'total',qcount.total,
  'current_position',l.current_position,
  'remaining_seconds',CASE WHEN a.started_at IS NOT NULL AND
    v_exam.duration_minutes IS NOT NULL AND a.status='in_progress' THEN
    greatest(0,extract(epoch from (a.started_at+
      make_interval(mins=>v_exam.duration_minutes)-now()))::integer)
    ELSE NULL END
 ) ORDER BY s.name),'[]'::jsonb) INTO v_students
 FROM public.students s
 LEFT JOIN public.exam_lobby l ON l.student_id=s.id AND l.exam_id=v_exam.id
 LEFT JOIN public.attempts a ON a.student_id=s.id AND a.exam_id=v_exam.id
 LEFT JOIN LATERAL (
  SELECT count(*)::int qty FROM public.answers ans
  WHERE ans.attempt_id=a.id AND ans.answer IS NOT NULL
    AND nullif(ans.answer->>'value','') IS NOT NULL
 ) ans ON true
 CROSS JOIN LATERAL (
   SELECT count(*)::int total FROM public.questions q
    WHERE q.exam_id=v_exam.id AND q.active AND q.type='objective'
 ) qcount
 WHERE s.active AND v_super.exam_id IS NOT NULL
  AND public._student_in_class(s.id,v_super.class_group);
 RETURN jsonb_build_object('enabled',coalesce(v_super.enabled,false),
  'class_group',v_super.class_group,'require_code',coalesce(v_super.require_code,false),
  'classes',v_groups,
  'is_active',v_exam.is_active,'students',v_students,
  'server_time',now());
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_supervision_authorize(p_exam_slug text, p_student_id uuid, p_authorize boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_super public.exam_supervision;v_lobby public.exam_lobby;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 SELECT * INTO v_super FROM public.exam_supervision WHERE exam_id=v_exam.id;
 IF NOT coalesce(v_super.enabled,false) THEN RAISE EXCEPTION 'Supervisão não habilitada';END IF;
 IF p_authorize IS NULL THEN RAISE EXCEPTION 'Ação inválida';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.students WHERE id=p_student_id
    AND public._student_in_class(id,v_super.class_group) AND active) THEN
   RAISE EXCEPTION 'Aluno não pertence à turma selecionada';
 END IF;
 SELECT * INTO v_lobby FROM public.exam_lobby
  WHERE exam_id=v_exam.id AND student_id=p_student_id FOR UPDATE;
 IF NOT FOUND THEN
   IF NOT p_authorize THEN
     RETURN jsonb_build_object('ok',true,'authorized',false);
   END IF;
   -- Pré-autorização não é presença: requested_at permanece NULL até que
   -- o aluno se identifique e entre efetivamente na sala de espera.
   INSERT INTO public.exam_lobby(
     exam_id,student_id,requested_at,authorized,authorized_at
   ) VALUES(v_exam.id,p_student_id,NULL,true,now())
   ON CONFLICT(exam_id,student_id) DO UPDATE SET
     authorized=true,authorized_at=now();
 ELSE
   IF NOT p_authorize AND EXISTS(SELECT 1 FROM public.attempts
      WHERE exam_id=v_exam.id AND student_id=p_student_id
      AND started_at IS NOT NULL) THEN
     RAISE EXCEPTION 'Não é possível revogar uma prova já iniciada';
   END IF;
   UPDATE public.exam_lobby SET authorized=p_authorize,
     authorized_at=CASE WHEN p_authorize THEN now() ELSE NULL END
   WHERE exam_id=v_exam.id AND student_id=p_student_id;
 END IF;
 RETURN jsonb_build_object('ok',true,'authorized',p_authorize);
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_supervision_authorize_all(p_exam_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_super public.exam_supervision;v_count integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 SELECT * INTO v_super FROM public.exam_supervision WHERE exam_id=v_exam.id;
 IF NOT coalesce(v_super.enabled,false) THEN RAISE EXCEPTION 'Supervisão não habilitada';END IF;
 UPDATE public.exam_lobby l SET authorized=true,authorized_at=now()
 FROM public.students s WHERE l.exam_id=v_exam.id AND s.id=l.student_id
 AND s.active AND public._student_in_class(s.id,v_super.class_group) AND NOT l.authorized
 AND l.lobby_allowed AND l.requested_at IS NOT NULL
 AND l.last_seen_at>now()-interval '45 seconds';
 GET DIAGNOSTICS v_count=ROW_COUNT;
 RETURN jsonb_build_object('ok',true,'authorized_count',v_count);
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_supervision_lobby_access(p_exam_slug text, p_student_id uuid, p_allow boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_group public.exam_supervision;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado'; END IF;
 IF p_allow IS NULL THEN RAISE EXCEPTION 'Ação inválida'; END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada'; END IF;
 SELECT * INTO v_group FROM public.exam_supervision
  WHERE exam_id=v_exam.id AND enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Supervisão não habilitada'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.students s
  WHERE s.id=p_student_id AND s.active AND public._student_in_class(s.id,v_group.class_group))
 THEN RAISE EXCEPTION 'Estudante fora da turma'; END IF;
 IF NOT p_allow AND EXISTS(SELECT 1 FROM public.attempts a
   WHERE a.exam_id=v_exam.id AND a.student_id=p_student_id
   AND a.started_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Não é possível revogar o pátio após início da prova';END IF;
 INSERT INTO public.exam_lobby(exam_id,student_id,requested_at,lobby_allowed,
  authorized,access_requested_at)
 VALUES(v_exam.id,p_student_id,NULL,p_allow,false,NULL)
 ON CONFLICT(exam_id,student_id) DO UPDATE SET
  lobby_allowed=EXCLUDED.lobby_allowed,
  last_seen_at=CASE WHEN EXCLUDED.lobby_allowed AND
     public.exam_lobby.access_requested_at IS NOT NULL THEN now()
     ELSE public.exam_lobby.last_seen_at END;
 RETURN jsonb_build_object('ok',true,'lobby_allowed',p_allow);
END;
$function$;

CREATE OR REPLACE FUNCTION public.teacher_lobby_chat_manage(p_exam_slug text, p_enabled boolean DEFAULT NULL::boolean, p_peer_messages boolean DEFAULT NULL::boolean, p_student_id uuid DEFAULT NULL::uuid, p_muted boolean DEFAULT NULL::boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE e public.exams;g public.exam_supervision;c public.lobby_chat_settings;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT * INTO g FROM public.exam_supervision WHERE exam_id=e.id;
 IF NOT FOUND THEN RAISE EXCEPTION 'A avaliação não tem turma vinculada';END IF;
 INSERT INTO public.lobby_chat_settings(exam_id,enabled,peer_messages)
 VALUES(e.id,false,true) ON CONFLICT DO NOTHING;
 IF p_enabled IS NOT NULL OR p_peer_messages IS NOT NULL THEN
 UPDATE public.lobby_chat_settings SET enabled=coalesce(p_enabled,enabled),
 peer_messages=coalesce(p_peer_messages,peer_messages),updated_at=now()
 WHERE exam_id=e.id;
 END IF;
 IF p_student_id IS NOT NULL THEN
   IF p_muted IS NULL THEN RAISE EXCEPTION 'Informe silenciar ou liberar';END IF;
   IF NOT EXISTS(SELECT 1 FROM public.students
     WHERE id=p_student_id AND public._student_in_class(id,g.class_group) AND active)
   THEN RAISE EXCEPTION 'Aluno fora da turma';END IF;
   INSERT INTO public.lobby_chat_mutes(exam_id,student_id,muted)
   VALUES(e.id,p_student_id,p_muted)
   ON CONFLICT(exam_id,student_id) DO UPDATE SET muted=excluded.muted;
 END IF;
 SELECT * INTO c FROM public.lobby_chat_settings WHERE exam_id=e.id;
 RETURN jsonb_build_object('enabled',c.enabled,'peer_messages',c.peer_messages);
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_lobby_chat_read(p_exam_slug text, p_after bigint DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE e public.exams;c public.lobby_chat_settings;v_messages jsonb;v_students jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT * INTO c FROM public.lobby_chat_settings WHERE exam_id=e.id;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',m.id,'body',m.body,'sender',coalesce(s.name,'Professor'),
   'recipient',CASE WHEN m.recipient_teacher THEN '@Professor'
    WHEN m.recipient_student_id IS NOT NULL THEN '@'||t.name
    ELSE 'Todos' END,
   'teacher_sender',m.sender_teacher) ORDER BY m.id),'[]'::jsonb)
 INTO v_messages
 FROM (SELECT * FROM public.lobby_chat_messages
 WHERE exam_id=e.id AND id>greatest(coalesce(p_after,0),0)
 ORDER BY id DESC LIMIT 50) m
 LEFT JOIN public.students s ON s.id=m.sender_student_id
 LEFT JOIN public.students t ON t.id=m.recipient_student_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,
  'muted',coalesce(z.muted,false)) ORDER BY s.name),'[]'::jsonb)
 INTO v_students FROM public.students s
 JOIN public.exam_supervision g ON g.exam_id=e.id AND public._student_in_class(s.id,g.class_group)
 LEFT JOIN public.lobby_chat_mutes z ON z.exam_id=e.id AND z.student_id=s.id
 WHERE s.active;
 RETURN jsonb_build_object('enabled',coalesce(c.enabled,false),
 'peer_messages',coalesce(c.peer_messages,true),
 'students',v_students,'messages',v_messages);
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_lobby_chat_send(p_exam_slug text, p_body text, p_student_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE e public.exams;g public.exam_supervision;v_body text;v_id bigint;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug;
 SELECT * INTO g FROM public.exam_supervision WHERE exam_id=e.id;
 IF NOT coalesce(g.enabled,false) THEN RAISE EXCEPTION 'Sala desativada';END IF;
 v_body:=btrim(regexp_replace(coalesce(p_body,''),'[[:cntrl:]]','','g'));
 IF length(v_body) NOT BETWEEN 1 AND 150 THEN RAISE EXCEPTION 'Mensagem deve ter até 150 caracteres';END IF;
 IF p_student_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.students
  WHERE id=p_student_id AND public._student_in_class(id,g.class_group) AND active)
 THEN RAISE EXCEPTION 'Destinatário fora da turma';END IF;
 INSERT INTO public.lobby_chat_messages(exam_id,sender_teacher,recipient_student_id,body)
 VALUES(e.id,true,p_student_id,v_body) RETURNING id INTO v_id;
 RETURN jsonb_build_object('ok',true,'id',v_id);
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_students_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
 'id',s.id,'name',s.name,'class_group',s.class_group,
 'active',s.active,'has_code',s.access_code IS NOT NULL,
 'extra_classes',coalesce((SELECT jsonb_agg(m.class_group ORDER BY m.class_group)
    FROM public.student_class_memberships m WHERE m.student_id=s.id),'[]'::jsonb)
 ) ORDER BY s.class_group,s.name),'[]'::jsonb)
 INTO result FROM public.students s;
 RETURN result;
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_class_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE classes_json jsonb; exams_json jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso do professor necessário';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'class_group',g.class_group,'student_count',g.qty,
  'exam_slug',e.slug,'exam_title',e.title,'exam_is_active',e.is_active,
  'assessment_mode',e.assessment_mode,
  'question_count',(SELECT count(*) FROM public.questions q WHERE q.exam_id=e.id AND q.active),
  'attempt_count',(SELECT count(*) FROM public.attempts a WHERE a.exam_id=e.id),
  'help_count',(SELECT count(*) FROM public.exam_lobby l
     WHERE l.exam_id=e.id AND l.help_requested_at IS NOT NULL
       AND (l.help_resolved_at IS NULL OR l.help_resolved_at<l.help_requested_at))
 ) ORDER BY g.class_group),'[]'::jsonb) INTO classes_json
 FROM (SELECT c.class_group,count(DISTINCT c.student_id)::int qty FROM (
   SELECT s.id student_id,s.class_group FROM public.students s
     WHERE s.active AND s.class_group IS NOT NULL AND btrim(s.class_group)<>''
   UNION
   SELECT m.student_id,m.class_group FROM public.student_class_memberships m
     JOIN public.students s ON s.id=m.student_id WHERE s.active
   ) c GROUP BY c.class_group) g
 LEFT JOIN public.class_current_exam c ON c.class_group=g.class_group
 LEFT JOIN public.exams e ON e.id=c.exam_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'slug',e.slug,'title',e.title,'is_active',e.is_active,
  'assessment_mode',e.assessment_mode,
  'question_count',(SELECT count(*) FROM public.questions q WHERE q.exam_id=e.id AND q.active),
  'attempt_count',(SELECT count(*) FROM public.attempts a WHERE a.exam_id=e.id)
 ) ORDER BY e.created_at DESC),'[]'::jsonb) INTO exams_json
 FROM public.exams e LEFT JOIN public.exam_presets p ON p.exam_id=e.id
 WHERE coalesce(p.archived,false)=false;
 RETURN jsonb_build_object('classes',classes_json,'exams',exams_json);
END;$function$;

CREATE OR REPLACE FUNCTION public.teacher_class_set_exam(p_class_group text, p_exam_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_previous uuid;v_count int;v_assigned text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso do professor necessário';END IF;
 IF p_class_group IS NULL OR btrim(p_class_group)=''
 THEN RAISE EXCEPTION 'Selecione uma turma';END IF;
 -- Serializa trocas concorrentes envolvendo a mesma turma.
 PERFORM pg_advisory_xact_lock(hashtext('modo-prova-class:'||p_class_group));
 SELECT count(*) INTO v_count FROM public.students
 WHERE active AND public._student_in_class(id,p_class_group);
 IF v_count=0 THEN RAISE EXCEPTION 'Turma sem estudantes ativos';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF v_exam.id IS NULL THEN RAISE EXCEPTION 'Selecione uma avaliação válida';END IF;
 IF EXISTS(SELECT 1 FROM public.exam_presets p
  WHERE p.exam_id=v_exam.id AND p.archived)
 THEN RAISE EXCEPTION 'Não é possível aplicar um preset arquivado';END IF;
 SELECT class_group INTO v_assigned FROM public.class_current_exam
 WHERE exam_id=v_exam.id AND class_group<>p_class_group;
 IF v_assigned IS NOT NULL
 THEN RAISE EXCEPTION 'Esta avaliação já está em uso na turma %',v_assigned;END IF;
 -- Uma prova que já possui registros de outra turma não pode ser reaproveitada.
 IF EXISTS(SELECT 1 FROM public.attempts a
   JOIN public.students s ON s.id=a.student_id
   WHERE a.exam_id=v_exam.id AND NOT public._student_in_class(s.id,p_class_group))
 THEN RAISE EXCEPTION 'A avaliação já possui tentativas de outra turma. Duplique o preset';END IF;
 SELECT exam_id INTO v_previous FROM public.class_current_exam
 WHERE class_group=p_class_group FOR UPDATE;
 IF v_previous IS DISTINCT FROM v_exam.id AND v_previous IS NOT NULL THEN
   IF EXISTS(SELECT 1 FROM public.attempts a
     WHERE a.exam_id=v_previous AND a.status IN ('in_progress','ready'))
   THEN RAISE EXCEPTION 'Há tentativas em andamento ou preparadas. Conclua-as antes de trocar a avaliação';END IF;
   IF EXISTS(SELECT 1 FROM public.exam_lobby l
     WHERE l.exam_id=v_previous AND l.lobby_allowed
       AND l.last_seen_at>now()-interval '45 seconds')
   THEN RAISE EXCEPTION 'Há estudantes presentes na sala de espera. Aguarde a saída antes de trocar a avaliação';END IF;
 END IF;
 INSERT INTO public.class_current_exam(class_group,exam_id,updated_by)
 VALUES(p_class_group,v_exam.id,auth.uid())
 ON CONFLICT(class_group) DO UPDATE SET exam_id=EXCLUDED.exam_id,
 updated_by=EXCLUDED.updated_by,updated_at=now();
 -- Nova aplicação exige uma nova liberação individual: nenhuma autorização
 -- antiga atravessa a troca de avaliação.
 IF v_previous IS DISTINCT FROM v_exam.id THEN
   UPDATE public.exam_lobby SET authorized=false
   WHERE exam_id=v_exam.id OR exam_id=v_previous;
 END IF;
 -- Somente a avaliação selecionada pode admitir alunos dessa turma.
 UPDATE public.exam_supervision SET enabled=false,updated_at=now()
 WHERE class_group=p_class_group AND exam_id<>v_exam.id AND enabled=true;
 INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code,updated_by)
 VALUES(v_exam.id,p_class_group,true,false,auth.uid())
 ON CONFLICT(exam_id) DO UPDATE SET
  class_group=EXCLUDED.class_group,enabled=true,
  require_code=false,updated_by=EXCLUDED.updated_by,updated_at=now();
 RETURN jsonb_build_object('ok',true,'class_group',p_class_group,
   'exam_slug',v_exam.slug,'exam_title',v_exam.title,'student_count',v_count);
END;$function$;

CREATE OR REPLACE FUNCTION public.student_class_directory()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 SELECT jsonb_build_object('classes',
   coalesce(jsonb_agg(jsonb_build_object('class_group',c.class_group)
       ORDER BY c.class_group),'[]'::jsonb))
 FROM public.class_current_exam c
 JOIN public.exam_supervision s ON s.exam_id=c.exam_id
   AND s.class_group=c.class_group AND s.enabled
 WHERE EXISTS(SELECT 1 FROM public.students st
   WHERE st.active AND public._student_in_class(st.id,c.class_group))
$function$;

CREATE OR REPLACE FUNCTION public.teacher_dashboard(p_exam_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE e public.exams; arr jsonb; hist jsonb; qcount integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT count(*) INTO qcount FROM public.questions
 WHERE exam_id=e.id AND active=true AND type='objective';
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'attempt_id',a.id,'student_name',s.name,
   'class_group',coalesce((SELECT g.class_group FROM public.exam_supervision g WHERE g.exam_id=a.exam_id),s.class_group),
   'status',a.status,'created_at',a.created_at,'started_at',a.started_at,
   'submitted_at',a.submitted_at,'occurrences',a.occurrences,
   'score',a.score,'max_score',a.max_score,
   'submission_reason',a.submission_reason,'resume_allowed',a.resume_allowed
 ) ORDER BY s.name),'[]'::jsonb) INTO arr
 FROM public.attempts a JOIN public.students s ON s.id=a.student_id
 WHERE a.exam_id=e.id;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'attempt_id',h.attempt_id,'student_name',h.student_name,
   'class_group',h.class_group,'status',h.status,'score',h.score,
   'max_score',h.max_score,'submitted_at',h.submitted_at,
   'submission_reason',h.submission_reason,'archived_at',h.archived_at
 ) ORDER BY h.submitted_at DESC,h.id DESC),'[]'::jsonb) INTO hist
 FROM public.grade_history h WHERE h.exam_id=e.id;
 RETURN jsonb_build_object(
   'exam_title',e.title,'duration_minutes',e.duration_minutes,
   'max_occurrences',e.max_occurrences,'is_active',e.is_active,
   'assessment_mode',e.assessment_mode,'question_count',qcount,
   'attempts',arr,'grade_history',hist);
END;$function$;

CREATE OR REPLACE FUNCTION public._archive_final_grade(p_attempt_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
 INSERT INTO public.grade_history (
   attempt_id,exam_id,student_id,exam_slug,exam_title,student_name,class_group,
   status,score,max_score,started_at,submitted_at,submission_reason,responses
 )
 SELECT a.id,a.exam_id,a.student_id,e.slug,e.title,s.name,
   coalesce((SELECT g.class_group FROM public.exam_supervision g WHERE g.exam_id=a.exam_id),s.class_group),
   a.status,a.score,a.max_score,a.started_at,a.submitted_at,a.submission_reason,
   coalesce((SELECT jsonb_agg(jsonb_build_object(
     'question_id',q.id,'position',q.position,'correct_answer',q.correct_answer,
     'points',q.points,'active',q.active,'answer',an.answer,'saved_at',an.saved_at
   ) ORDER BY q.position) FROM public.questions q
   LEFT JOIN public.answers an ON an.question_id=q.id AND an.attempt_id=a.id
   WHERE q.exam_id=a.exam_id),'[]'::jsonb)
 FROM public.attempts a
 JOIN public.exams e ON e.id=a.exam_id
 JOIN public.students s ON s.id=a.student_id
 WHERE a.id=p_attempt_id AND a.status IN ('submitted','auto_submitted')
 AND a.score IS NOT NULL AND a.max_score IS NOT NULL AND a.submitted_at IS NOT NULL
 ON CONFLICT (attempt_id) DO NOTHING;
END;$function$;
