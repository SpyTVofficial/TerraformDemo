#cloud-config
package_update: true
packages:
  - nginx
runcmd:
  - [ sh, -c, 'mkdir -p /var/www/html && cat > /var/www/html/index.html <<"EOF"\n${index_html}\nEOF' ]
  - [ sh, -c, 'cat > /var/www/html/script.js <<"EOF"\n${script_js}\nEOF' ]
  - [ sh, -c, 'cat > /var/www/html/style.css <<"EOF"\n${style_css}\nEOF' ]
  - [ sh, -c, 'chown -R www-data:www-data /var/www/html' ]
  - [ systemctl, restart, nginx ]
cloud_final_message: "The system is finally up"
