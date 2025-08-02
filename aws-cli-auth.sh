#!/bin/bash

# AWS SSO Profile Manager
# Usage: aws-dev [command] [args...]
# Place this script in your PATH or add as a function to your .zshrc

AWS_DEV_SCRIPT_VERSION="1.0.0"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored output
print_status() {
    echo -e "${BLUE}[AWS-DEV]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to find project config file
find_project_config() {
    local current_dir="$(pwd)"
    local config_file=""
    
    # Look for config files in current directory and parent directories
    while [[ "$current_dir" != "/" ]]; do
        if [[ -f "$current_dir/.aws-profile" ]]; then
            config_file="$current_dir/.aws-profile"
            break
        elif [[ -f "$current_dir/aws-profile.conf" ]]; then
            config_file="$current_dir/aws-profile.conf"
            break
        elif [[ -f "$current_dir/package.json" ]] && grep -q '"aws-profile"' "$current_dir/package.json" 2>/dev/null; then
            config_file="$current_dir/package.json"
            break
        fi
        current_dir="$(dirname "$current_dir")"
    done
    
    echo "$config_file"
}

# Function to extract profile from config file
get_profile_from_config() {
    local config_file="$1"
    local profile=""
    
    if [[ -z "$config_file" ]]; then
        return 1
    fi
    
    case "$(basename "$config_file")" in
        .aws-profile|aws-profile.conf)
            # Simple text file with just the profile name
            profile="$(cat "$config_file" | head -n1 | xargs)"
            ;;
        package.json)
            # Extract from package.json
            profile="$(grep '"aws-profile"' "$config_file" | sed 's/.*"aws-profile"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' | xargs)"
            ;;
    esac
    
    echo "$profile"
}

# Function to check if AWS SSO session is valid
check_sso_session() {
    local profile="$1"
    
    # Try to get caller identity to test if session is valid
    AWS_PROFILE="$profile" aws sts get-caller-identity >/dev/null 2>&1
    return $?
}

# Function to perform SSO login
sso_login() {
    local profile="$1"
    
    print_status "AWS SSO session expired or invalid for profile: $profile"
    print_status "Initiating SSO login..."
    
    if AWS_PROFILE="$profile" aws sso login; then
        print_success "SSO login successful for profile: $profile"
        return 0
    else
        print_error "SSO login failed for profile: $profile"
        return 1
    fi
}

# Function to ensure valid SSO session
ensure_valid_session() {
    local profile="$1"
    
    print_status "Checking SSO session for profile: $profile"
    
    if check_sso_session "$profile"; then
        print_success "SSO session is valid for profile: $profile"
        return 0
    else
        if sso_login "$profile"; then
            return 0
        else
            return 1
        fi
    fi
}

# Function to run command with profile
run_with_profile() {
    local profile="$1"
    shift
    local command="$@"
    
    if ensure_valid_session "$profile"; then
        print_status "Running command with profile $profile: $command"
        AWS_PROFILE="$profile" eval "$command"
        local exit_code=$?
        
        if [[ $exit_code -eq 0 ]]; then
            print_success "Command completed successfully"
        else
            print_error "Command failed with exit code: $exit_code"
        fi
        
        return $exit_code
    else
        print_error "Cannot establish valid SSO session. Aborting."
        return 1
    fi
}

# Function to show help
show_help() {
    cat << EOF
AWS SSO Profile Manager v${AWS_DEV_SCRIPT_VERSION}

USAGE:
    aws-dev [command] [args...]

DESCRIPTION:
    Automatically manages AWS SSO profiles for development projects.
    Looks for project configuration in the following order:
    1. .aws-profile (contains profile name)
    2. aws-profile.conf (contains profile name)
    3. package.json (with "aws-profile" field)

COMMANDS:
    [any command]     Run command with project's AWS profile
    init [profile]    Create .aws-profile file with specified profile
    profile           Show current project's AWS profile
    login             Force SSO login for current project's profile
    help              Show this help message

EXAMPLES:
    aws-dev npm run dev                 # Run with auto-detected profile
    aws-dev "npm run build && npm test" # Run multiple commands
    aws-dev init my-project-profile     # Initialize project config
    aws-dev profile                     # Show current profile
    aws-dev login                       # Force login

CONFIG FILES:
    .aws-profile or aws-profile.conf:
        my-aws-profile-name
    
    package.json:
        {
            "name": "my-project",
            "aws-profile": "my-aws-profile-name",
            ...
        }
EOF
}

# Main script logic
main() {
    case "${1:-}" in
        help|--help|-h)
            show_help
            return 0
            ;;
        init)
            if [[ -z "$2" ]]; then
                print_error "Profile name required. Usage: aws-dev init <profile-name>"
                return 1
            fi
            echo "$2" > .aws-profile
            print_success "Created .aws-profile with profile: $2"
            return 0
            ;;
        profile)
            local config_file="$(find_project_config)"
            if [[ -n "$config_file" ]]; then
                local profile="$(get_profile_from_config "$config_file")"
                if [[ -n "$profile" ]]; then
                    print_success "Current project profile: $profile (from $(basename "$config_file"))"
                else
                    print_error "Could not parse profile from: $config_file"
                    return 1
                fi
            else
                print_error "No AWS profile configuration found in current project"
                return 1
            fi
            ;;
        login)
            local config_file="$(find_project_config)"
            if [[ -z "$config_file" ]]; then
                print_error "No AWS profile configuration found in current project"
                return 1
            fi
            
            local profile="$(get_profile_from_config "$config_file")"
            if [[ -z "$profile" ]]; then
                print_error "Could not determine AWS profile from configuration"
                return 1
            fi
            
            sso_login "$profile"
            ;;
        "")
            print_error "No command specified. Use 'aws-dev help' for usage information."
            return 1
            ;;
        *)
            # Find and parse project configuration
            local config_file="$(find_project_config)"
            if [[ -z "$config_file" ]]; then
                print_error "No AWS profile configuration found in current project"
                print_warning "Create one using: aws-dev init <profile-name>"
                return 1
            fi
            
            local profile="$(get_profile_from_config "$config_file")"
            if [[ -z "$profile" ]]; then
                print_error "Could not determine AWS profile from configuration"
                return 1
            fi
            
            print_status "Using profile: $profile (from $(basename "$config_file"))"
            run_with_profile "$profile" "$@"
            ;;
    esac
}

# Run main function with all arguments
main "$@"
