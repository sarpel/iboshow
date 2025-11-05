#!/bin/bash
#
# IboShow - Automated Installation Script
# For Raspberry Pi Zero 2W with Raspberry Pi OS Lite 32-bit
# Video loop player with web interface
#

set -e  # Exit on error

echo "======================================"
echo "IboShow Installation Script"
echo "======================================"
echo ""

# Configuration
VIDEO_DIR="/home/sarpel/videos"
USER="sarpel"
WEB_PORT=8000

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

print_status() {
    echo -e "${GREEN}[✓]${NC} $1"
}

print_error() {
    echo -e "${RED}[✗]${NC} $1"
}

print_info() {
    echo -e "${YELLOW}[i]${NC} $1"
}

# Check if running as root
if [ "$EUID" -ne 0 ]; then 
    print_error "Please run as root (sudo ./install.sh)"
    exit 1
fi

# Check if user exists
if ! id "$USER" &>/dev/null; then
    print_error "User $USER does not exist!"
    exit 1
fi
print_status "User $USER found"

# Update system
print_info "Updating system packages..."
apt update && apt upgrade -y
print_status "System updated"

# Install required packages
print_info "Installing required packages..."
apt install -y mpv python3-pip python3-flask
print_status "Packages installed"

# Disable CPU throttling
print_info "Configuring thermal throttling..."
if ! grep -q "temp_soft_limit=70" /boot/firmware/config.txt; then
    echo "temp_soft_limit=70" >> /boot/firmware/config.txt
fi
if ! grep -q "temp_limit=80" /boot/firmware/config.txt; then
    echo "temp_limit=80" >> /boot/firmware/config.txt
fi
print_status "Throttling limits configured"

# Force 720p60 HDMI output
print_info "Configuring HDMI to 720p60..."
if ! grep -q "video=HDMI-A-1:1280x720@60" /boot/firmware/cmdline.txt; then
    sed -i 's/$/ video=HDMI-A-1:1280x720@60/' /boot/firmware/cmdline.txt
fi
print_status "HDMI configured"

# Create video directory
print_info "Creating video directory..."
mkdir -p "$VIDEO_DIR"
chown -R "$USER:$USER" "$VIDEO_DIR"
chmod 755 "$VIDEO_DIR"
print_status "Video directory created: $VIDEO_DIR"

# Create video loop systemd service
print_info "Creating video loop service..."
cat > /etc/systemd/system/videoloop.service << 'EOF'
[Unit]
Description=Video Loop Player
After=multi-user.target

[Service]
Type=simple
User=sarpel
WorkingDirectory=/home/sarpel/videos
ExecStartPre=/bin/bash -c 'find /home/sarpel/videos -type f \( -iname "*.mp4" -o -iname "*.m4v" \) | sort > /home/sarpel/videos/playlist.m3u'
ExecStart=/usr/bin/mpv --no-terminal --fs --loop-playlist=inf --really-quiet --mute=yes --vo=gpu --gpu-context=drm --vf=scale=1280:720:force_original_aspect_ratio=decrease,format=yuv420p --playlist=/home/sarpel/videos/playlist.m3u
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

print_status "Video loop service created"

# Create Flask web application
print_info "Creating web interface..."
cat > /home/$USER/video_web.py << 'PYEOF'
from flask import Flask, request, render_template_string, send_from_directory
import os

app = Flask(__name__)

VIDEO_DIR = "/home/sarpel/videos"
ALLOWED_EXT = {".mp4", ".m4v"}  # Basit filtre: MP4 kapsayıcı önerilir (H.264/AAC)

HTML = '''
<!doctype html>
<title>IboShow Video Manager</title>
<h2>IboShow Video Klasörü</h2>
<ul>
  {% for video in videos %}
    <li>{{ video }} 
      (<a href="/download/{{ video }}">indir</a> | 
      <a href="/delete/{{ video }}">sil</a>)
    </li>
  {% endfor %}
</ul>
<hr>
<h3>Yeni Video Yükle</h3>
<form method=post enctype=multipart/form-data>
  <input type=file name=video accept=".mp4,.m4v,video/mp4">
  <input type=submit value=Yükle>
</form>

<hr>
<h3>Ibrahim İçin Bilgilendirme</h3>
<textarea readonly style="width:100%;height:260px;">
Çalıştırma Gereksinimleri
-------------------------
• Dosya formatı: MP4 (.mp4 /.m4v)
• Video codec: H.264 (AVC) — Profil: High@L4.0 veya daha düşük olsun.
• Ses: AAC-LC (Stereo). Muhtemelen sessiz isteniyor. Ses akışı olmayabilir.
• Önerilen çözünürlük: Maksimum 1280x720 (720p), 25/30 fps Bundan sonrasında videonun akıcılığı senle allah arasında olur.
• Bitrate önerisi: 2–4 Mbps 
• Dosya adları: Türkçe karakter ve boşluklardan kaçın (stabilite için)

Uyumsuz Dosyayı Uyumluya Dönüştürme (Kısa Rehber)
-------------------------------------------------
1) HandBrake uygulamasını indir:
   • Open Source → Source dosyasını seç.
   • Preset: "Fast 720p30" seç.
   • Video sekmesi: 
       - Video Codec: H.264 (x264)
       - Framerate: 30 (Constant)
       - Encoder Preset: Very Fast (veya Faster/Veryfast)
       - RF (Quality): 20–22 arası (düşük = daha iyi kalite, daha büyük dosya)
   • Audio: AAC (160 kbps, Stereo) veya sessiz istiyorsan track'i remove et.
   • Container: MP4
   • Start Encode.

2) HandBrake (terminal üzerinden kullanasın varsa):
   handbrakecli -i "GirdiDosyasi.mkv" -o "Cikis720p.mp4" \
     -e x264 -q 21 -r 30 --pfr -a 1 -E av_aac -B 160 -6 stereo \
     -f mp4 --optimize --width 1280 --height 720 --maxHeight 720

3) Ücretsiz Web Servisi:
   • "Video to MP4 (H.264) converter" tipi bir serviste:
       - Format: MP4
       - Codec: H.264 (AVC)
       - Resolution: 1280x720
       - Framerate: 30 fps
       - Audio: AAC-LC (isteğe bağlı, sessiz de olabilir)
   • Dönüştürdükten sonra dosyayı indirip aletin web sayfasına yükle.

Performans Notu
---------------
• 720p H.264, 25/30 fps hedefle.
• Gerekiyorsa 540p/480p ile termal/CPU yükünü daha da azalt.
• Uzun oynatımlarda istikrar için dosya boyutlarını makul tutun (ör. 2–4 Mbps).
</textarea>
'''

@app.route('/', methods=['GET', 'POST'])
def index():
    if request.method == 'POST':
        f = request.files.get('video')
        if f and f.filename:
            _, ext = os.path.splitext(f.filename.lower())
            target = os.path.join(VIDEO_DIR, f.filename)
            # Basit uzantı filtresi (kapsayıcı düzeyinde). Codec kontrolü yapılmaz.
            if ext in ALLOWED_EXT:
                f.save(target)
            else:
                # Uyumlu değilse reddet ve bilgi ver (basit metin yanıtı).
                return ("Desteklenmeyen dosya türü cınım. Lütfen MP4 (H.264/AAC) yükle. "
                        "Sayfadaki 'Bilgilendirme' bölümündeki dönüştürme rehberine bak. "
                        "Ya da beni arayıver 5 dk. "
                        " <a href='/'>Geri dön</a>")
    videos = sorted(os.listdir(VIDEO_DIR))
    return render_template_string(HTML, videos=videos)

@app.route('/delete/<path:filename>')
def delete(filename):
    try:
        os.remove(os.path.join(VIDEO_DIR, filename))
    except FileNotFoundError:
        pass
    return "Silindi! <a href='/'>Geri dön</a>"

@app.route('/download/<path:filename>')
def download(filename):
    return send_from_directory(VIDEO_DIR, filename, as_attachment=True)

if __name__ == '__main__':
    os.makedirs(VIDEO_DIR, exist_ok=True)
    app.run(host='0.0.0.0', port=8000)
PYEOF

chmod +x /home/$USER/video_web.py
chown "$USER:$USER" /home/$USER/video_web.py
print_status "Web interface created"

# Create web service
print_info "Creating web service..."
cat > /etc/systemd/system/video-web.service << 'EOF'
[Unit]
Description=IboShow Web Interface
After=network.target

[Service]
Type=simple
User=sarpel
WorkingDirectory=/home/sarpel
ExecStart=/usr/bin/python3 /home/sarpel/video_web.py
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

print_status "Web service created"

# Configure autologin
print_info "Configuring autologin..."
mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf << EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin $USER --noclear %I \$TERM
EOF

print_status "Autologin configured"

# Enable and start services
print_info "Enabling services..."
systemctl daemon-reload
systemctl enable videoloop.service
systemctl enable video-web.service
print_status "Services enabled"

echo ""
echo "======================================"
print_status "Installation Complete!"
echo "======================================"
echo ""
print_info "Configuration Summary:"
echo "  • User: $USER"
echo "  • Video Directory: $VIDEO_DIR"
echo "  • Web Interface: http://iboshow.local:$WEB_PORT"
echo "  • Services:"
echo "    - videoloop.service (video player)"
echo "    - video-web.service (web interface)"
echo ""
print_info "Next Steps:"
echo "  1. Reboot the system: sudo reboot"
echo "  2. Access web interface from browser"
echo "  3. Upload videos via web or SSH"
echo ""
print_info "Useful Commands:"
echo "  • Check temperature: vcgencmd measure_temp"
echo "  • Restart video player: sudo systemctl restart videoloop.service"
echo "  • View logs: journalctl -u videoloop.service -f"
echo "  • Web service status: systemctl status video-web.service"
echo ""
print_info "Reboot required to apply all changes"
echo ""

# Offer to reboot
read -p "Reboot now? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    print_status "Rebooting..."
    reboot
else
    print_info "Please reboot manually to complete setup: sudo reboot"
fi
