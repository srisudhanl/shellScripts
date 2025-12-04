#!/usr/bin/env python3
"""
Conversation to Markdown Script
Generates Markdown summary of user prompts and Claude responses from a folder's conversation data.

Usage:
    python3 05_conversation_to_pdf.py [folder_path]
    
If no folder_path provided, uses current directory.
Output: conversation_summary.md
"""

import os
import sys
import json
import argparse
from pathlib import Path
from datetime import datetime


def folder_path_to_claude_project(folder_path):
    """
    Convert folder path to Claude project folder name.
    
    Pattern: /home/user/path -> -home-user-path
    Replace: / -> -, _ -> -
    """
    abs_path = os.path.abspath(folder_path)
    claude_project_name = abs_path.replace('/', '-').replace('_', '-')
    return claude_project_name


def find_claude_conversations(folder_path):
    """Find all JSONL conversation files for the given folder path."""
    claude_project_name = folder_path_to_claude_project(folder_path)
    claude_projects_dir = os.path.expanduser("~/.claude/projects/")
    project_dir = os.path.join(claude_projects_dir, claude_project_name)
    
    if not os.path.exists(project_dir):
        print(f"❌ No Claude project found for: {folder_path}")
        print(f"   Expected: {project_dir}")
        return []
    
    jsonl_files = list(Path(project_dir).glob("*.jsonl"))
    print(f"✅ Found {len(jsonl_files)} conversation file(s) in: {project_dir}")
    return jsonl_files


def parse_jsonl_conversation(jsonl_file):
    """Parse JSONL file and extract user/assistant message pairs."""
    messages = []
    
    with open(jsonl_file, 'r', encoding='utf-8') as f:
        for line in f:
            try:
                data = json.loads(line.strip())
                
                if data.get('type') == 'user':
                    # User message
                    content = data.get('message', {}).get('content', '')
                    timestamp = data.get('timestamp', '')
                    messages.append({
                        'type': 'user',
                        'content': content,
                        'timestamp': timestamp
                    })
                
                elif data.get('type') == 'assistant':
                    # Assistant message
                    message_data = data.get('message', {})
                    content_list = message_data.get('content', [])
                    
                    # Extract text content from content list
                    text_content = ""
                    if isinstance(content_list, list):
                        for content_item in content_list:
                            if isinstance(content_item, dict) and content_item.get('type') == 'text':
                                text_content += content_item.get('text', '')
                            elif isinstance(content_item, dict) and content_item.get('type') == 'tool_use':
                                # Skip tool use entries for cleaner output
                                continue
                    
                    timestamp = data.get('timestamp', '')
                    if text_content.strip():  # Only add if there's actual content
                        messages.append({
                            'type': 'assistant',
                            'content': text_content,
                            'timestamp': timestamp
                        })
                        
            except json.JSONDecodeError as e:
                print(f"⚠️  Skipping malformed JSON line: {e}")
                continue
    
    return messages


def format_timestamp(iso_timestamp):
    """Convert ISO timestamp to YYYY-MM-DD<br>HH:MM:SS format."""
    try:
        dt = datetime.fromisoformat(iso_timestamp.replace('Z', '+00:00'))
        return dt.strftime('%Y-%m-%d<br>%H:%M:%S')
    except:
        return iso_timestamp[:19] if len(iso_timestamp) >= 19 else iso_timestamp


def create_markdown(messages, output_file, folder_path):
    """Generate Markdown table from conversation messages."""
    with open(output_file, 'w', encoding='utf-8') as f:
        # Header
        f.write(f"# Conversation Summary\n\n")
        f.write(f"**Folder:** `{folder_path}`\n\n")
        f.write(f"**Generated:** {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}\n\n")
        
        # Table header
        f.write("| DateTime | User | Claude |\n")
        f.write("|----------|------|--------|\n")
        
        # Messages
        for msg in messages:
            # Message content - handle both string and list types
            raw_content = msg['content']
            if isinstance(raw_content, list):
                # If content is a list, try to extract text
                content = ""
                for item in raw_content:
                    if isinstance(item, dict) and item.get('type') == 'text':
                        content += item.get('text', '')
                    elif isinstance(item, str):
                        content += item
            else:
                content = str(raw_content)
            
            # Skip empty messages
            if not content.strip():
                continue
            
            # Format timestamp
            formatted_time = format_timestamp(msg['timestamp'])
            
            # Handle multi-line content for table cells
            content = content.replace('\n', '<br>')
            content = content.replace('|', '\\|')  # Escape pipe characters
            
            # Write table row
            if msg['type'] == 'user':
                f.write(f"| {formatted_time} | {content} |  |\n")
            else:
                f.write(f"| {formatted_time} |  | {content} |\n")
    
    print(f"✅ Markdown generated: {output_file}")


def main():
    parser = argparse.ArgumentParser(description='Generate Markdown from Claude conversation data')
    parser.add_argument('folder_path', nargs='?', default=os.getcwd(),
                       help='Folder path to generate conversation summary for (default: current directory)')
    
    args = parser.parse_args()
    folder_path = os.path.abspath(args.folder_path)
    
    print(f"📁 Generating conversation summary for: {folder_path}")
    
    # Find conversation files
    jsonl_files = find_claude_conversations(folder_path)
    if not jsonl_files:
        sys.exit(1)
    
    # Parse all conversations
    all_messages = []
    for jsonl_file in jsonl_files:
        print(f"📖 Parsing: {jsonl_file}")
        messages = parse_jsonl_conversation(jsonl_file)
        all_messages.extend(messages)
    
    if not all_messages:
        print("❌ No messages found in conversation files")
        sys.exit(1)
    
    print(f"✅ Found {len(all_messages)} total messages")
    
    # Generate Markdown
    output_file = os.path.join(folder_path, "conversation_summary.md")
    create_markdown(all_messages, output_file, folder_path)


if __name__ == "__main__":
    main()