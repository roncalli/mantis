<?php
# Configurações extras do MantisBT (carregado depois do config_inc.php gerado).
# Referência completa: config_defaults_inc.php e
# https://mantisbt.org/docs/master/en-US/Admin_Guide/html-desktop/#admin.config
#
# Depois de editar: docker compose restart mantis

# Exemplos:
# $g_allow_signup = OFF;               # desativa auto-cadastro de usuários
# $g_default_home_page = 'my_view_page.php';
# $g_show_realname = ON;
# $g_logo_image = 'images/mantis_logo.png';

# O administrador define a senha no cadastro do usuário (campos "Senha" e
# "Confirmar Senha" aparecem em Gerenciar Usuários > Criar Nova Conta).
# Com ON (padrão do Mantis) o usuário recebe por e-mail um link para criar a
# própria senha; sem SMTP configurado, a conta ficaria com senha em branco.
$g_send_reset_password = OFF;
