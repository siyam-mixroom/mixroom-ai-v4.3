"""Presentation copy for the app's supported English/Korean/Japanese locales.

This module contains no authorization, outbox or recipient-selection behavior.
"""

def language_code(value):
    code = str(value or '').strip().lower().replace('_', '-').split('-')[0]
    return code if code in {'en', 'ko', 'ja'} else 'en'


COPY = {
    'en': {
        'invalid': 'This project link is invalid.', 'disabled': 'Project sharing is not enabled.', 'unavailable': 'Project sharing is unavailable. Please retry.',
        'project': 'shared project', 'owner': 'The project owner', 'requester': 'A user',
        'view': 'View', 'edit': 'Edit', 'open': 'Open in Mixroom', 'get': 'Get Mixroom',
        'heading': 'Open your shared project',
        'invited_signin': 'Sign in to the Mixroom account that was invited.',
        'signin': 'Sign in to your Mixroom account.',
        'check': 'Your current access will be checked in the app.',
        'return': 'If you install or update Mixroom, return to this page and select Open in Mixroom.',
        'invitation_subject': 'Mixroom: invitation to {title}',
        'invitation': '{name} invited you to {action} {title} ({role} access).',
        'invitation_detail': 'Sign in to the invited account. The project also appears in Shared with Me.',
        'removed_subject': 'Mixroom: project access removed',
        'removed': 'Your direct access to {title} was removed.',
        'removed_detail': 'View access may remain through an enabled Anyone link. Previously downloaded content may remain on your device.',
        'edit_request_subject': 'Mixroom: Edit access requested',
        'edit_request': '{name} requested Edit access to {title}.',
        'access_request_subject': 'Mixroom: project access requested',
        'access_request': '{name} requested access to {title}.',
        'review': 'Open Mixroom and choose Share project → Review Requests to approve or decline.',
        'edit_declined_subject': 'Mixroom: Edit access request declined',
        'edit_declined': 'Your request for Edit access to {title} was declined.',
        'view_unchanged': 'Your View access is unchanged.',
        'link_view': 'Current View access depends on the project sharing settings.',
        'access_declined_subject': 'Mixroom: project access request declined',
        'access_declined': 'Your request for access to a shared project was declined.',
        'no_access': 'No project access was granted.',
        'changed_subject': 'Mixroom: project access updated',
        'changed': 'You now have {role} access to {title}.',
        'reopen': 'Reopen the project in Mixroom to use your verified access.',
    },
    'ko': {
        'invalid': '올바르지 않은 프로젝트 링크입니다.', 'disabled': '프로젝트 공유가 활성화되지 않았습니다.', 'unavailable': '프로젝트 공유를 사용할 수 없습니다. 다시 시도하세요.',
        'project': '공유 프로젝트', 'owner': '프로젝트 소유자', 'requester': '사용자',
        'view': '보기', 'edit': '편집', 'open': 'Mixroom에서 열기', 'get': 'Mixroom 다운로드',
        'heading': '공유 프로젝트 열기',
        'invited_signin': '초대받은 Mixroom 계정으로 로그인하세요.',
        'signin': 'Mixroom 계정으로 로그인하세요.',
        'check': '현재 접근 권한은 앱에서 확인됩니다.',
        'return': 'Mixroom을 설치하거나 업데이트한 후 이 페이지로 돌아와 Mixroom에서 열기를 선택하세요.',
        'invitation_subject': 'Mixroom: {title} 초대',
        'invitation': '{name}님이 {title} 프로젝트의 {role} 권한을 공유했습니다.',
        'invitation_detail': '초대받은 계정으로 로그인하세요. 프로젝트는 공유받은 프로젝트에도 표시됩니다.',
        'removed_subject': 'Mixroom: 프로젝트 접근 권한 제거',
        'removed': '{title} 프로젝트의 직접 접근 권한이 제거되었습니다.',
        'removed_detail': '활성화된 모든 사용자용 링크를 통해 보기 권한은 유지될 수 있습니다. 이미 다운로드한 콘텐츠는 기기에 남을 수 있습니다.',
        'edit_request_subject': 'Mixroom: 편집 권한 요청',
        'edit_request': '{name}님이 {title} 프로젝트의 편집 권한을 요청했습니다.',
        'access_request_subject': 'Mixroom: 프로젝트 접근 권한 요청',
        'access_request': '{name}님이 {title} 프로젝트의 접근 권한을 요청했습니다.',
        'review': 'Mixroom에서 프로젝트 공유 → 요청 검토를 선택하여 승인하거나 거절하세요.',
        'edit_declined_subject': 'Mixroom: 편집 권한 요청 거절',
        'edit_declined': '{title} 프로젝트의 편집 권한 요청이 거절되었습니다.',
        'view_unchanged': '보기 권한은 유지됩니다.',
        'link_view': '현재 보기 권한은 프로젝트 공유 설정에 따라 달라집니다.',
        'access_declined_subject': 'Mixroom: 프로젝트 접근 권한 요청 거절',
        'access_declined': '공유 프로젝트의 접근 권한 요청이 거절되었습니다.',
        'no_access': '프로젝트 접근 권한이 부여되지 않았습니다.',
        'changed_subject': 'Mixroom: 프로젝트 접근 권한 변경',
        'changed': '{title} 프로젝트의 권한이 {role} 권한으로 변경되었습니다.',
        'reopen': '확인된 권한으로 사용하려면 Mixroom에서 프로젝트를 다시 여세요.',
    },
    'ja': {
        'invalid': 'このプロジェクトリンクは無効です。', 'disabled': 'プロジェクト共有は有効になっていません。', 'unavailable': 'プロジェクト共有を利用できません。再試行してください。',
        'project': '共有プロジェクト', 'owner': 'プロジェクトのオーナー', 'requester': 'ユーザー',
        'view': '閲覧', 'edit': '編集', 'open': 'Mixroomで開く', 'get': 'Mixroomをダウンロード',
        'heading': '共有プロジェクトを開く',
        'invited_signin': '招待されたMixroomアカウントでログインしてください。',
        'signin': 'Mixroomアカウントでログインしてください。',
        'check': '現在のアクセス権はアプリで確認されます。',
        'return': 'Mixroomのインストールまたは更新後、このページに戻り「Mixroomで開く」を選択してください。',
        'invitation_subject': 'Mixroom: {title}への招待',
        'invitation': '{name}さんから{title}への{role}権限の招待が届きました。',
        'invitation_detail': '招待されたアカウントでログインしてください。プロジェクトは「共有されたプロジェクト」にも表示されます。',
        'removed_subject': 'Mixroom: プロジェクトのアクセス権が削除されました',
        'removed': '{title}への直接のアクセス権が削除されました。',
        'removed_detail': '有効な全員向けリンクから引き続き閲覧できる場合があります。ダウンロード済みの内容はデバイスに残る場合があります。',
        'edit_request_subject': 'Mixroom: 編集権限のリクエスト',
        'edit_request': '{name}さんが{title}への編集権限をリクエストしました。',
        'access_request_subject': 'Mixroom: プロジェクトへのアクセス権のリクエスト',
        'access_request': '{name}さんが{title}へのアクセス権をリクエストしました。',
        'review': 'Mixroomで「プロジェクトを共有」→「リクエストを確認」を選び、承認または拒否してください。',
        'edit_declined_subject': 'Mixroom: 編集権限のリクエストが拒否されました',
        'edit_declined': '{title}への編集権限のリクエストは拒否されました。',
        'view_unchanged': '閲覧権限は変更されていません。',
        'link_view': '現在の閲覧権限はプロジェクトの共有設定によって異なります。',
        'access_declined_subject': 'Mixroom: アクセス権のリクエストが拒否されました',
        'access_declined': '共有プロジェクトへのアクセス権のリクエストは拒否されました。',
        'no_access': 'プロジェクトのアクセス権は付与されていません。',
        'changed_subject': 'Mixroom: プロジェクトのアクセス権が更新されました',
        'changed': '{title}への{role}権限が付与されました。',
        'reopen': 'Mixroomでプロジェクトを開き直し、確認済みの権限を使用してください。',
    },
}


def project_email_copy(kind, locale, title, *, name='', role='viewer', link_viewer=False):
    copy = COPY[language_code(locale)]
    params = {'title': title, 'name': name, 'role': copy['edit' if role == 'editor' else 'view'],
              'action': 'edit' if role == 'editor' else 'view'}
    if kind == 'project_invitation':
        subject, intro, detail = 'invitation_subject', 'invitation', 'invitation_detail'
    elif kind == 'project_access_removed':
        subject, intro, detail = 'removed_subject', 'removed', 'removed_detail'
    elif kind in {'project_edit_request', 'project_access_request'}:
        key = 'edit_request' if kind == 'project_edit_request' else 'access_request'
        subject, intro, detail = key + '_subject', key, 'review'
    elif kind in {'project_edit_request_declined', 'project_access_request_declined'}:
        key = 'edit_declined' if kind == 'project_edit_request_declined' else 'access_declined'
        subject, intro = key + '_subject', key
        detail = 'no_access' if key == 'access_declined' else 'link_view' if link_viewer else 'view_unchanged'
    else:
        subject, intro, detail = 'changed_subject', 'changed', 'reopen'
    return tuple(copy[key].format(**params) for key in (subject, intro, detail)) + (copy['open'],)
