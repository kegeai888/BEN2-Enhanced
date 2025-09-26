#!/bin/bash

# =================================================================
# BEN2 智能背景擦除工具 - 启动脚本
# 作者: 科哥
# 功能: 智能启动管理，端口检测，进程清理，资源监控
# =================================================================

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
NC='\033[0m' # No Color

# 配置参数
APP_PORT=7860
APP_FILE="app.py"
LOG_FILE="app.log"
PID_FILE="app.pid"

# 打印标题
print_banner() {
    echo -e "${BLUE}=================================================================${NC}"
    echo -e "${WHITE}🎨 BEN2 智能背景擦除工具 - 启动管理器${NC}"
    echo -e "${CYAN}📱 端口: ${APP_PORT} | 🐍 Python: $(python --version 2>&1 | cut -d' ' -f2)${NC}"
    echo -e "${BLUE}=================================================================${NC}"
}

# 打印日志函数
log_info() {
    echo -e "${GREEN}[INFO]${NC} $(date '+%H:%M:%S') - $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $(date '+%H:%M:%S') - $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $(date '+%H:%M:%S') - $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $(date '+%H:%M:%S') - $1"
}

# 检查系统资源
check_system_resources() {
    log_info "🔍 检查系统资源状态..."

    # 检查内存使用情况
    if command -v free >/dev/null 2>&1; then
        MEMORY_INFO=$(free -h | grep "Mem:")
        MEMORY_USED=$(echo $MEMORY_INFO | awk '{print $3}')
        MEMORY_TOTAL=$(echo $MEMORY_INFO | awk '{print $2}')
        MEMORY_PERCENT=$(free | grep "Mem:" | awk '{printf("%.1f", ($3/$2) * 100.0)}')

        echo -e "   💾 内存使用: ${MEMORY_USED}/${MEMORY_TOTAL} (${MEMORY_PERCENT}%)"

        # 内存使用超过90%时警告
        if [ $(echo "$MEMORY_PERCENT > 90" | awk '{if($1>$3) print 1; else print 0}') -eq 1 ]; then
            log_warn "内存使用过高 (${MEMORY_PERCENT}%)，建议清理后再启动"
        fi
    fi

    # 检查磁盘空间
    if command -v df >/dev/null 2>&1; then
        DISK_USAGE=$(df -h . | tail -1 | awk '{print $5}' | sed 's/%//')
        DISK_INFO=$(df -h . | tail -1)
        echo -e "   💿 磁盘使用: $(echo $DISK_INFO | awk '{print $3"/"$2}') (${DISK_USAGE}%)"

        if [ "$DISK_USAGE" -gt 90 ]; then
            log_warn "磁盘空间不足 (${DISK_USAGE}%)，可能影响应用运行"
        fi
    fi

    # 检查GPU状态（如果有的话）
    if command -v nvidia-smi >/dev/null 2>&1; then
        log_info "🎮 检测到NVIDIA GPU，获取状态..."
        GPU_INFO=$(nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu --format=csv,noheader,nounits 2>/dev/null | head -1)
        if [ ! -z "$GPU_INFO" ]; then
            GPU_NAME=$(echo $GPU_INFO | cut -d',' -f1 | xargs)
            GPU_MEM_USED=$(echo $GPU_INFO | cut -d',' -f2 | xargs)
            GPU_MEM_TOTAL=$(echo $GPU_INFO | cut -d',' -f3 | xargs)
            GPU_UTIL=$(echo $GPU_INFO | cut -d',' -f4 | xargs)
            echo -e "   🎮 GPU: ${GPU_NAME}"
            echo -e "   📊 GPU显存: ${GPU_MEM_USED}MB/${GPU_MEM_TOTAL}MB (使用率: ${GPU_UTIL}%)"
        fi
    else
        echo -e "   🎮 GPU: 未检测到NVIDIA GPU，将使用CPU处理"
    fi

    echo ""
}

# 检查端口占用
check_port() {
    log_info "🔍 检查端口 ${APP_PORT} 占用状况..."

    # 使用多种方法检查端口占用
    local port_in_use=false
    local pids=""

    # 方法1: 使用netstat
    if command -v netstat >/dev/null 2>&1; then
        pids=$(netstat -tlnp 2>/dev/null | grep ":${APP_PORT} " | awk '{print $7}' | cut -d'/' -f1 | grep -v "^$")
    fi

    # 方法2: 使用ss（如果netstat不可用）
    if [ -z "$pids" ] && command -v ss >/dev/null 2>&1; then
        pids=$(ss -tlnp 2>/dev/null | grep ":${APP_PORT} " | grep -o 'pid=[0-9]*' | cut -d'=' -f2)
    fi

    # 方法3: 使用lsof
    if [ -z "$pids" ] && command -v lsof >/dev/null 2>&1; then
        pids=$(lsof -ti:${APP_PORT} 2>/dev/null)
    fi

    if [ ! -z "$pids" ]; then
        port_in_use=true
        log_warn "端口 ${APP_PORT} 被以下进程占用:"

        for pid in $pids; do
            if [ ! -z "$pid" ] && [ "$pid" != "-" ]; then
                if ps -p $pid > /dev/null 2>&1; then
                    PROCESS_INFO=$(ps -p $pid -o pid,ppid,cmd --no-headers 2>/dev/null)
                    if [ ! -z "$PROCESS_INFO" ]; then
                        echo -e "   🔸 PID: $pid - $(echo $PROCESS_INFO | awk '{print $3, $4, $5, $6}' | cut -c1-60)"
                    else
                        echo -e "   🔸 PID: $pid - 进程信息无法获取"
                    fi
                fi
            fi
        done

        echo ""
        read -p "是否要终止这些进程？ (y/N): " -n 1 -r
        echo ""

        if [[ $REPLY =~ ^[Yy]$ ]]; then
            log_info "🔄 正在终止占用端口的进程..."
            for pid in $pids; do
                if [ ! -z "$pid" ] && [ "$pid" != "-" ]; then
                    if ps -p $pid > /dev/null 2>&1; then
                        log_info "终止进程 PID: $pid"
                        kill -TERM $pid 2>/dev/null
                        sleep 2

                        # 如果进程仍然存在，使用 KILL 信号
                        if ps -p $pid > /dev/null 2>&1; then
                            log_warn "进程 $pid 未响应 TERM 信号，使用 KILL 信号"
                            kill -KILL $pid 2>/dev/null
                            sleep 1
                        fi

                        if ps -p $pid > /dev/null 2>&1; then
                            log_error "无法终止进程 $pid"
                        else
                            log_success "进程 $pid 已终止"
                        fi
                    fi
                fi
            done
        else
            log_error "用户取消操作，无法启动应用"
            exit 1
        fi
    else
        log_success "端口 ${APP_PORT} 可用"
    fi
}

# 检查依赖
check_dependencies() {
    log_info "📦 检查应用依赖..."

    # 检查Python
    if ! command -v python >/dev/null 2>&1; then
        log_error "Python 未安装或不在 PATH 中"
        exit 1
    fi

    # 检查主应用文件
    if [ ! -f "$APP_FILE" ]; then
        log_error "应用文件 $APP_FILE 不存在"
        exit 1
    fi

    # 检查模型文件
    if [ ! -f "models/BEN2_Base.pth" ]; then
        log_warn "模型文件 models/BEN2_Base.pth 不存在，将尝试从 Hugging Face 下载"
    else
        MODEL_SIZE=$(ls -lh models/BEN2_Base.pth | awk '{print $5}')
        log_success "模型文件已找到 (大小: ${MODEL_SIZE})"
    fi

    # 检查关键Python包
    log_info "检查关键Python依赖包..."

    python -c "
import sys
packages = ['torch', 'gradio', 'PIL', 'numpy', 'cv2', 'psutil']
missing = []

for package in packages:
    try:
        if package == 'PIL':
            import PIL
        elif package == 'cv2':
            import cv2
        else:
            __import__(package)
        print(f'   ✅ {package}: 已安装')
    except ImportError:
        print(f'   ❌ {package}: 未安装')
        missing.append(package)

if missing:
    print(f'\n缺少依赖包: {missing}')
    print('请运行: pip install -r requirements.txt')
    sys.exit(1)
    " 2>/dev/null

    if [ $? -ne 0 ]; then
        log_error "依赖检查失败，请检查 requirements.txt 并安装依赖"
        exit 1
    fi
}

# 清理旧的日志和PID文件
cleanup_old_files() {
    log_info "🧹 清理旧文件..."

    # 清理PID文件
    if [ -f "$PID_FILE" ]; then
        OLD_PID=$(cat $PID_FILE)
        if ps -p $OLD_PID > /dev/null 2>&1; then
            log_warn "检测到旧进程 (PID: $OLD_PID)，正在终止..."
            kill -TERM $OLD_PID 2>/dev/null
            sleep 3
            if ps -p $OLD_PID > /dev/null 2>&1; then
                kill -KILL $OLD_PID 2>/dev/null
            fi
        fi
        rm -f $PID_FILE
    fi

    # 轮转日志文件
    if [ -f "$LOG_FILE" ]; then
        LOG_SIZE=$(stat -f%z "$LOG_FILE" 2>/dev/null || stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)
        if [ "$LOG_SIZE" -gt 10485760 ]; then  # 10MB
            log_info "日志文件过大，进行轮转..."
            mv "$LOG_FILE" "${LOG_FILE}.old"
        fi
    fi
}

# 启动应用
start_app() {
    log_info "🚀 启动 BEN2 背景擦除工具..."

    # 设置环境变量
    export PYTHONUNBUFFERED=1
    export CUDA_VISIBLE_DEVICES=0  # 如果有多GPU，只使用第一个

    # 启动应用并记录PID
    python $APP_FILE > $LOG_FILE 2>&1 &
    APP_PID=$!
    echo $APP_PID > $PID_FILE

    log_info "应用进程PID: $APP_PID"
    log_info "日志文件: $LOG_FILE"

    # 等待应用启动
    log_info "⏳ 等待应用启动 (最多等待60秒)..."

    for i in {1..60}; do
        if ps -p $APP_PID > /dev/null 2>&1; then
            # 检查端口是否开始监听
            if command -v nc >/dev/null 2>&1; then
                if nc -z localhost $APP_PORT 2>/dev/null; then
                    break
                fi
            elif command -v netstat >/dev/null 2>&1; then
                if netstat -tln 2>/dev/null | grep -q ":${APP_PORT} "; then
                    break
                fi
            fi
        else
            log_error "应用进程意外退出"
            cat $LOG_FILE | tail -10
            exit 1
        fi

        echo -n "."
        sleep 1
    done

    echo ""

    # 验证应用状态
    if ps -p $APP_PID > /dev/null 2>&1; then
        log_success "应用启动成功！"
        echo ""
        echo -e "${PURPLE}=================================================================${NC}"
        echo -e "${WHITE}🎉 BEN2 智能背景擦除工具已启动${NC}"
        echo -e "${CYAN}🌐 访问地址: ${WHITE}http://localhost:${APP_PORT}${NC}"
        echo -e "${CYAN}📋 进程PID:  ${WHITE}${APP_PID}${NC}"
        echo -e "${CYAN}📄 日志文件: ${WHITE}${LOG_FILE}${NC}"
        echo -e "${PURPLE}=================================================================${NC}"
        echo ""
        echo -e "${YELLOW}💡 提示:${NC}"
        echo -e "   • 使用 ${WHITE}Ctrl+C${NC} 或 ${WHITE}./start_app.sh stop${NC} 停止应用"
        echo -e "   • 使用 ${WHITE}tail -f $LOG_FILE${NC} 查看实时日志"
        echo -e "   • 首次启动需要加载模型，请耐心等待"
        echo ""

        # 尝试自动打开浏览器（仅在图形界面环境）
        if command -v xdg-open >/dev/null 2>&1 && [ "$DISPLAY" ]; then
            log_info "尝试自动打开浏览器..."
            xdg-open "http://localhost:${APP_PORT}" 2>/dev/null &
        fi

    else
        log_error "应用启动失败"
        echo -e "${RED}最近的错误日志:${NC}"
        if [ -f "$LOG_FILE" ]; then
            tail -20 $LOG_FILE
        fi
        exit 1
    fi
}

# 停止应用
stop_app() {
    log_info "🛑 停止应用..."

    if [ -f "$PID_FILE" ]; then
        APP_PID=$(cat $PID_FILE)
        if ps -p $APP_PID > /dev/null 2>&1; then
            log_info "终止进程 PID: $APP_PID"
            kill -TERM $APP_PID

            # 等待进程正常退出
            for i in {1..10}; do
                if ! ps -p $APP_PID > /dev/null 2>&1; then
                    break
                fi
                sleep 1
            done

            # 如果进程仍然存在，强制终止
            if ps -p $APP_PID > /dev/null 2>&1; then
                log_warn "进程未响应，强制终止..."
                kill -KILL $APP_PID
            fi

            if ! ps -p $APP_PID > /dev/null 2>&1; then
                log_success "应用已停止"
            else
                log_error "无法停止应用进程"
            fi
        else
            log_warn "PID文件存在但进程不存在"
        fi
        rm -f $PID_FILE
    else
        log_warn "PID文件不存在，尝试通过端口查找进程..."

        # 通过端口查找并终止进程
        if command -v lsof >/dev/null 2>&1; then
            PIDS=$(lsof -ti:$APP_PORT 2>/dev/null)
            for pid in $PIDS; do
                if [ ! -z "$pid" ]; then
                    log_info "终止端口占用进程 PID: $pid"
                    kill -TERM $pid 2>/dev/null
                fi
            done
        fi
    fi
}

# 查看应用状态
status_app() {
    log_info "📊 检查应用状态..."

    if [ -f "$PID_FILE" ]; then
        APP_PID=$(cat $PID_FILE)
        if ps -p $APP_PID > /dev/null 2>&1; then
            echo -e "${GREEN}✅ 应用正在运行${NC}"
            echo -e "   PID: $APP_PID"
            echo -e "   端口: $APP_PORT"
            echo -e "   启动时间: $(ps -o lstart= -p $APP_PID 2>/dev/null | xargs)"

            # 检查端口监听状态
            if command -v netstat >/dev/null 2>&1; then
                if netstat -tln 2>/dev/null | grep -q ":${APP_PORT} "; then
                    echo -e "   状态: ${GREEN}端口正在监听${NC}"
                else
                    echo -e "   状态: ${YELLOW}进程存在但端口未监听${NC}"
                fi
            fi

            # 显示资源使用情况
            if command -v ps >/dev/null 2>&1; then
                CPU_MEM=$(ps -p $APP_PID -o %cpu,%mem --no-headers 2>/dev/null)
                if [ ! -z "$CPU_MEM" ]; then
                    echo -e "   资源: CPU $(echo $CPU_MEM | awk '{print $1}')%, 内存 $(echo $CPU_MEM | awk '{print $2}')%"
                fi
            fi

        else
            echo -e "${RED}❌ PID文件存在但进程未运行${NC}"
            rm -f $PID_FILE
        fi
    else
        echo -e "${YELLOW}⚠️  应用未运行${NC}"
    fi

    # 检查端口占用
    if command -v netstat >/dev/null 2>&1; then
        PORT_INFO=$(netstat -tln 2>/dev/null | grep ":${APP_PORT} ")
        if [ ! -z "$PORT_INFO" ]; then
            echo -e "   端口 $APP_PORT: ${GREEN}正在监听${NC}"
        else
            echo -e "   端口 $APP_PORT: ${RED}未被占用${NC}"
        fi
    fi
}

# 显示日志
show_logs() {
    if [ -f "$LOG_FILE" ]; then
        echo -e "${CYAN}📄 应用日志 ($LOG_FILE):${NC}"
        echo -e "${BLUE}=================================================================${NC}"
        tail -50 $LOG_FILE
        echo -e "${BLUE}=================================================================${NC}"
        echo -e "${YELLOW}💡 使用 'tail -f $LOG_FILE' 查看实时日志${NC}"
    else
        log_warn "日志文件不存在"
    fi
}

# 显示帮助信息
show_help() {
    echo -e "${CYAN}🔧 BEN2 启动脚本使用说明:${NC}"
    echo ""
    echo -e "${WHITE}用法:${NC}"
    echo -e "  $0 [command]"
    echo ""
    echo -e "${WHITE}命令:${NC}"
    echo -e "  ${GREEN}start${NC}    启动应用 (默认)"
    echo -e "  ${RED}stop${NC}     停止应用"
    echo -e "  ${BLUE}restart${NC}  重启应用"
    echo -e "  ${YELLOW}status${NC}   查看应用状态"
    echo -e "  ${PURPLE}logs${NC}     显示应用日志"
    echo -e "  ${CYAN}help${NC}     显示此帮助信息"
    echo ""
    echo -e "${WHITE}示例:${NC}"
    echo -e "  $0              # 启动应用"
    echo -e "  $0 start        # 启动应用"
    echo -e "  $0 stop         # 停止应用"
    echo -e "  $0 restart      # 重启应用"
    echo -e "  $0 status       # 查看状态"
    echo ""
}

# 主函数
main() {
    print_banner

    case "${1:-start}" in
        start)
            check_system_resources
            check_dependencies
            check_port
            cleanup_old_files
            start_app
            ;;
        stop)
            stop_app
            ;;
        restart)
            stop_app
            sleep 2
            check_system_resources
            check_dependencies
            check_port
            cleanup_old_files
            start_app
            ;;
        status)
            status_app
            ;;
        logs)
            show_logs
            ;;
        help|--help|-h)
            show_help
            ;;
        *)
            log_error "未知命令: $1"
            show_help
            exit 1
            ;;
    esac
}

# 捕获 Ctrl+C 信号
trap 'echo -e "\n${YELLOW}接收到中断信号，正在停止应用...${NC}"; stop_app; exit 0' INT TERM

# 执行主函数
main "$@"