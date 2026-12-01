-- 030: nomes na sala, chat retomado somente após finalização e retorno seguro ao pátio.
-- Não altera questões, respostas, tentativas nem notas existentes.
CREATE OR REPLACE FUNCTION public.student_lobby_state(p_lobby_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_lobby public.exam_lobby;v_exam public.exams;v_peers jsonb;
BEGIN
 SELECT * INTO v_lobby FROM public.exam_lobby WHERE lobby_token=p_lobby_token;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sessão da sala de espera inválida';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE id=v_lobby.exam_id;
 IF NOT EXISTS(SELECT 1 FROM public.exam_supervision WHERE exam_id=v_exam.id AND enabled) THEN
  RAISE EXCEPTION 'Sala de espera desativada';END IF;
 UPDATE public.exam_lobby SET last_seen_at=now(),lobby_allowed=true,
     requested_at=coalesce(requested_at,now())
 WHERE lobby_token=p_lobby_token;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',substr(md5(l.student_id::text),1,10),
  'x',l.avatar_x,'y',l.avatar_y,'style',l.avatar_style,
  'emote',l.emote,'self',l.student_id=v_lobby.student_id,
  'first_name',split_part(btrim(s.name),' ',1)
 ) ORDER BY l.student_id),'[]'::jsonb) INTO v_peers
 FROM public.exam_lobby l JOIN public.students s ON s.id=l.student_id AND s.active WHERE l.exam_id=v_exam.id
 AND l.lobby_allowed AND l.requested_at IS NOT NULL
 AND l.last_seen_at>now()-interval '45 seconds';
 RETURN jsonb_build_object('finished',EXISTS(SELECT 1 FROM public.attempts a
    WHERE a.exam_id=v_exam.id AND a.student_id=v_lobby.student_id
    AND a.status IN ('submitted','auto_submitted')),
  'authorized',v_lobby.authorized,
  'lobby_allowed',true,
  'is_active',public._exam_available(v_exam),
  'peers',v_peers,
  'help_pending',v_lobby.help_requested_at IS NOT NULL AND
    (v_lobby.help_resolved_at IS NULL OR v_lobby.help_resolved_at<v_lobby.help_requested_at),
  'server_time',now());
END;$function$;

CREATE OR REPLACE FUNCTION public._lobby_chat_student(p_token uuid)
 RETURNS exam_lobby
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE l public.exam_lobby; s public.students;
BEGIN
 SELECT * INTO l FROM public.exam_lobby WHERE lobby_token=p_token;
 IF NOT FOUND OR NOT l.lobby_allowed OR l.requested_at IS NULL
 THEN RAISE EXCEPTION 'Sala de espera inválida';END IF;
 SELECT * INTO s FROM public.students WHERE id=l.student_id AND active;
 IF NOT FOUND OR NOT EXISTS(
   SELECT 1 FROM public.exam_supervision g
   WHERE g.exam_id=l.exam_id AND g.enabled AND public._student_in_class(s.id,g.class_group))
 THEN RAISE EXCEPTION 'Turma não autorizada';END IF;
 -- Durante a prova a conversa permanece bloqueada; após finalizar,
 -- o estudante pode conversar novamente no pátio da turma.
 IF EXISTS(SELECT 1 FROM public.attempts a
  WHERE a.exam_id=l.exam_id AND a.student_id=l.student_id
    AND a.status NOT IN ('submitted','auto_submitted'))
 THEN RAISE EXCEPTION 'Conversa suspensa enquanto a prova está em andamento';END IF;
 RETURN l;
END;$function$;

CREATE OR REPLACE FUNCTION public.student_lobby_chat_read(p_lobby_token uuid, p_after bigint DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE l public.exam_lobby; c public.lobby_chat_settings; v_muted boolean;
 v_peers jsonb;v_messages jsonb;
BEGIN
 l:=public._lobby_chat_student(p_lobby_token);
 SELECT * INTO c FROM public.lobby_chat_settings WHERE exam_id=l.exam_id;
 IF NOT coalesce(c.enabled,false) THEN
  RETURN jsonb_build_object('enabled',false,'messages','[]'::jsonb,
   'peers','[]'::jsonb,'peer_messages',false,'muted',false);END IF;
 SELECT coalesce(muted,false) INTO v_muted
 FROM public.lobby_chat_mutes WHERE exam_id=l.exam_id AND student_id=l.student_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',substr(md5(q.student_id::text),1,10),
  'handle',split_part(btrim(s.name),' ',1),
  'self',q.student_id=l.student_id) ORDER BY q.student_id),'[]'::jsonb)
 INTO v_peers
 FROM public.exam_lobby q JOIN public.students s ON s.id=q.student_id AND s.active
 WHERE q.exam_id=l.exam_id AND q.lobby_allowed
  AND q.requested_at IS NOT NULL
  AND q.last_seen_at>now()-interval '45 seconds'
  AND NOT EXISTS(SELECT 1 FROM public.attempts a
    WHERE a.exam_id=q.exam_id AND a.student_id=q.student_id
    AND a.status NOT IN ('submitted','auto_submitted'));
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',m.id,'body',m.body,
  'sender',CASE WHEN m.sender_teacher THEN 'Professor'
      WHEN m.sender_student_id=l.student_id THEN 'Você'
      ELSE coalesce(split_part(btrim(sender_student.name),' ',1),'Colega') END,
  'recipient',CASE WHEN m.recipient_teacher THEN '@Professor'
     WHEN m.recipient_student_id IS NOT NULL THEN
       '@'||coalesce(split_part(btrim(recipient_student.name),' ',1),'Colega')
     ELSE 'Todos' END,
  'teacher_sender',m.sender_teacher,
  'sender_id',CASE WHEN m.sender_student_id IS NOT NULL
    THEN substr(md5(m.sender_student_id::text),1,10) ELSE NULL END,
  'public_message',m.recipient_student_id IS NULL AND NOT m.recipient_teacher,
  'self',m.sender_student_id=l.student_id)
  ORDER BY m.id),'[]'::jsonb) INTO v_messages
 FROM (SELECT * FROM public.lobby_chat_messages m
   WHERE m.exam_id=l.exam_id AND m.id>greatest(coalesce(p_after,0),0)
    AND (m.recipient_student_id IS NULL AND NOT m.recipient_teacher
       OR m.sender_student_id=l.student_id
       OR m.recipient_student_id=l.student_id)
   ORDER BY m.id DESC LIMIT 35) m
 LEFT JOIN public.students sender_student ON sender_student.id=m.sender_student_id
 LEFT JOIN public.students recipient_student ON recipient_student.id=m.recipient_student_id;
 RETURN jsonb_build_object('enabled',true,'peer_messages',c.peer_messages,
  'muted',coalesce(v_muted,false),'peers',v_peers,'messages',v_messages);
END;$function$;

CREATE OR REPLACE FUNCTION public.student_lobby_chat_send(p_lobby_token uuid, p_body text, p_recipient text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE l public.exam_lobby;c public.lobby_chat_settings;
 v_to uuid;v_teacher boolean:=false;v_body text;v_id bigint;
BEGIN
 l:=public._lobby_chat_student(p_lobby_token);
 SELECT * INTO c FROM public.lobby_chat_settings WHERE exam_id=l.exam_id;
 IF NOT coalesce(c.enabled,false) THEN RAISE EXCEPTION 'Conversa desativada';END IF;
 IF EXISTS(SELECT 1 FROM public.lobby_chat_mutes
 WHERE exam_id=l.exam_id AND student_id=l.student_id AND muted)
 THEN RAISE EXCEPTION 'Envio suspenso pelo professor';END IF;
 v_body:=btrim(regexp_replace(coalesce(p_body,''),'[[:cntrl:]]','','g'));
 IF length(v_body) NOT BETWEEN 1 AND 150 THEN
  RAISE EXCEPTION 'Mensagem deve conter de 1 a 150 caracteres';END IF;
 IF p_recipient='teacher' THEN
   v_teacher:=true;
 ELSIF nullif(p_recipient,'') IS NOT NULL THEN
   IF NOT c.peer_messages THEN RAISE EXCEPTION 'Mensagens entre colegas desativadas';END IF;
   SELECT q.student_id INTO v_to FROM public.exam_lobby q
   WHERE q.exam_id=l.exam_id AND q.student_id<>l.student_id
    AND substr(md5(q.student_id::text),1,10)=lower(p_recipient)
    AND q.last_seen_at>now()-interval '45 seconds'
    AND NOT EXISTS(SELECT 1 FROM public.attempts a WHERE
      a.exam_id=q.exam_id AND a.student_id=q.student_id
      AND a.status NOT IN ('submitted','auto_submitted'));
   IF NOT FOUND THEN RAISE EXCEPTION 'Destinatário não está na sala';END IF;
 ELSIF NOT c.peer_messages THEN
   RAISE EXCEPTION 'Somente mensagens ao professor estão habilitadas';
 END IF;
 -- Serializa envios da mesma sessão para aplicar limite antiflood
 -- mesmo quando o navegador dispara requisições concorrentes.
 PERFORM pg_advisory_xact_lock(hashtext(l.lobby_token::text));
 IF EXISTS(SELECT 1 FROM public.lobby_chat_messages m
 WHERE m.exam_id=l.exam_id AND m.sender_student_id=l.student_id
 AND m.created_at>now()-interval '3 seconds') THEN
  RAISE EXCEPTION 'Aguarde 3 segundos para enviar outra mensagem';END IF;
 INSERT INTO public.lobby_chat_messages(exam_id,sender_student_id,
  recipient_student_id,recipient_teacher,body)
 VALUES(l.exam_id,l.student_id,v_to,v_teacher,v_body) RETURNING id INTO v_id;
 RETURN jsonb_build_object('ok',true,'id',v_id);
END;$function$;

CREATE FUNCTION public.student_lobby_return(p_lobby_token uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE v_lobby public.exam_lobby;v_super public.exam_supervision;
BEGIN
 -- Token aleatório da sala, validado pelo banco. Somente quem já concluiu
 -- a tentativa desta avaliação pode entrar no pátio de pós-prova.
 SELECT * INTO v_lobby FROM public.exam_lobby
 WHERE lobby_token=p_lobby_token FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sessão da sala inválida';END IF;
 SELECT * INTO v_super FROM public.exam_supervision
 WHERE exam_id=v_lobby.exam_id AND enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sala de espera desativada';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.students s WHERE s.id=v_lobby.student_id
     AND s.active AND public._student_in_class(s.id,v_super.class_group))
 THEN RAISE EXCEPTION 'Aluno fora da turma';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.attempts a
   WHERE a.exam_id=v_lobby.exam_id AND a.student_id=v_lobby.student_id
     AND a.status IN ('submitted','auto_submitted'))
 THEN RAISE EXCEPTION 'Conclua a avaliação antes de retornar à sala';END IF;
 UPDATE public.exam_lobby SET
   lobby_allowed=true,authorized=false,authorized_at=NULL,
   requested_at=now(),last_seen_at=now()
 WHERE exam_id=v_lobby.exam_id AND student_id=v_lobby.student_id;
 RETURN jsonb_build_object('ok',true,'finished',true,'lobby_token',v_lobby.lobby_token);
END;$fn$;
REVOKE ALL ON FUNCTION public.student_lobby_return(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.student_lobby_return(uuid) TO anon,authenticated;
